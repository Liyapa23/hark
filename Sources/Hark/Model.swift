import AppKit
import AVFoundation
import HarkCore
import Observation
import ServiceManagement

/// Timings and errors only, never what was said. Helps find out why a dictation did not work.
enum Log {
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hark/hark.log")
    private static let q = DispatchQueue(label: "hark.log")
    static func note(_ s: String) {
        let line = "\(Date().formatted(.iso8601)) \(s)\n"
        q.async {
            if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > 300_000 { try? FileManager.default.removeItem(at: file) }
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            guard let h = try? FileHandle(forWritingTo: file) else { return }
            defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8))
        }
    }
    static func flush() { q.sync {} }
}

/// Everything the screens show, and the path from key press to pasted text.
@MainActor @Observable
final class Model {
    enum Phase: Equatable { case idle, listening, finishing, note(String) }
    enum Keep: String, CaseIterable, Identifiable { case forever, month, never
        var id: String { rawValue }
        var name: String { switch self { case .forever: "Until I delete it"; case .month: "For 30 days"; case .never: "Never" } } }

    // What the bar shows
    var phase: Phase = .idle
    var words = ""
    var level: Float = 0
    var handsFree = false
    var tidying = false

    // What the window shows
    var entries: [Entry] = []
    var terms: [Term] = []
    var stats = Stats()
    var search = "" { didSet { refresh() } }
    var micAllowed = false
    var keysAllowed = false
    var modelReady = false
    var modelProblem: String?
    var installing = false
    var flowRunning = false
    var notice: String?
    var ready: Bool { micAllowed && keysAllowed && modelReady }

    // Settings
    @ObservationIgnored private let d: UserDefaults
    var talkKey: TalkKey { didSet { d.set(talkKey.rawValue, forKey: "talkKey"); keys.key = talkKey } }
    var micUID: String { didSet { d.set(micUID, forKey: "mic"); mic.deviceUID = micUID.isEmpty ? nil : micUID; if micAllowed { mic.prepare() } } }
    var liveWords: Bool { didSet { d.set(liveWords, forKey: "liveWords"); recogniser.warm(live: liveWords) } }
    var removeFillers: Bool { didSet { d.set(removeFillers, forKey: "removeFillers") } }
    var spokenCommands: Bool { didSet { d.set(spokenCommands, forKey: "spokenCommands") } }
    var sounds: Bool { didSet { d.set(sounds, forKey: "sounds") } }
    var keep: Keep { didSet { d.set(keep.rawValue, forKey: "keep"); applyKeep(); refresh() } }
    var startsAtLogin: Bool { didSet { guard startsAtLogin != oldValue else { return }
        do { if startsAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { notice = "macOS did not allow that: \(error.localizedDescription)" } } }

    @ObservationIgnored let store: Store
    @ObservationIgnored let recogniser = Recogniser()
    @ObservationIgnored let mic = Mic()
    @ObservationIgnored let keys: Keys
    @ObservationIgnored let paster: Paster
    @ObservationIgnored private var current: Dictation?
    @ObservationIgnored private var lastPaste: (app: pid_t, text: String, at: Date, typed: Int)?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private let spell = NSSpellChecker.shared
    @ObservationIgnored var openWindow: () -> Void = {}

    /// What one dictation needs to know from start to finish.
    final class Dictation {
        let take: Take, app: NSRunningApplication?
        var before: String?, tidy = false
        init(take: Take, app: NSRunningApplication?) { self.take = take; self.app = app }
    }

    init(store: Store, defaults: UserDefaults = .standard, paster: Paster? = nil) {
        self.store = store; d = defaults; self.paster = paster ?? Paster()
        d.register(defaults: ["liveWords": true, "removeFillers": true, "spokenCommands": true, "sounds": true])
        let k = TalkKey(rawValue: d.string(forKey: "talkKey") ?? "") ?? .fn
        talkKey = k; keys = Keys(key: k)
        micUID = d.string(forKey: "mic") ?? ""
        liveWords = d.bool(forKey: "liveWords"); removeFillers = d.bool(forKey: "removeFillers"); spokenCommands = d.bool(forKey: "spokenCommands"); sounds = d.bool(forKey: "sounds")
        keep = Keep(rawValue: d.string(forKey: "keep") ?? "") ?? .forever
        startsAtLogin = SMAppService.mainApp.status == .enabled
        mic.deviceUID = micUID.isEmpty ? nil : micUID
        keys.onAction = { [weak self] a in MainActor.assumeIsolated { self?.act(a) } }
        keys.onPasteLast = { [weak self] in MainActor.assumeIsolated { self?.pasteLast() } }
        keys.onCopyLast = { [weak self] in MainActor.assumeIsolated { self?.copyLast() } }
        mic.onLost = { [weak self] why in DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(why); self?.finish() } } }
        applyKeep(); refresh()
    }

    func launch() async {
        await loadModel()
        checkPermissions()
        Log.note("started: key \(talkKey.rawValue), mic \(micAllowed), keys \(keysAllowed), model \(modelReady) \(modelProblem ?? "")")
    }
    func loadModel() async {
        do { try await recogniser.load(live: liveWords); modelReady = true; modelProblem = nil }
        catch { modelReady = false; modelProblem = error.localizedDescription }
    }
    func installModel() async {
        installing = true; defer { installing = false }
        do { try await Recogniser.install(); await loadModel() } catch { modelProblem = "The download did not finish: \(error.localizedDescription)" }
    }
    func checkPermissions() {
        micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let trusted = AXIsProcessTrusted()
        if trusted, trustedAtLaunch == false { relaunch(); return }
        if trustedAtLaunch == nil { trustedAtLaunch = trusted }
        keysAllowed = trusted
        if keysAllowed, !keys.isRunning { keysAllowed = keys.start() }
        if micAllowed { mic.prepare() }
        flowRunning = NSWorkspace.shared.runningApplications.contains { ($0.localizedName ?? "").hasPrefix("Wispr Flow") }
    }

    @ObservationIgnored private var trustedAtLaunch: Bool?
    /// macOS can keep key presses from an app that was already open when Accessibility was switched on.
    private func relaunch() {
        trustedAtLaunch = true
        Log.note("Accessibility switched on: restarting"); Log.flush()
        let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in DispatchQueue.main.async { exit(0) } }
    }

    // MARK: From key press to pasted text

    func act(_ a: HoldMachine.Action) {
        Log.note("key: \(a)")
        switch a {
        case .start: start()
        case .finish: finish()
        case .cancel: cancel()
        case .handsFree: handsFree = true
        case .tidy: if current != nil { if let p = Tidy.problem { notice = p } else { current?.tidy = true; tidying = true } }
        }
    }

    func start() {
        guard micAllowed, modelReady, let format = recogniser.format, let take = recogniser.take(live: liveWords) else {
            Log.note("cannot start: mic \(micAllowed), model \(modelReady), format \(recogniser.format != nil)")
            keys.reset(); show(modelReady ? "Allow the microphone first" : "Still loading, one moment"); if !micAllowed { openWindow() }; return
        }
        let app = NSWorkspace.shared.frontmostApplication
        let dict = Dictation(take: take, app: app)
        current = dict; words = ""; level = 0; handsFree = false; tidying = false; noteTask?.cancel(); phase = .listening
        take.begin { [weak self] s in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.current === dict { self?.words = s } } } }
        mic.start(format: format, level: { [weak self] l in DispatchQueue.main.async { MainActor.assumeIsolated { if let self { self.level = max(l, self.level * 0.8) } } } },
                  sink: { take.feed($0) },
                  failed: { [weak self] e in DispatchQueue.main.async { MainActor.assumeIsolated { Log.note("mic failed: \(e.localizedDescription)"); self?.keys.reset(); self?.cancel(); self?.show(e.localizedDescription) } } })
        if sounds { NSSound(named: "Tink")?.play() }
        paster.remember()
        if let pid = app?.processIdentifier {
            if let l = lastPaste, l.app == pid, l.typed == keys.typed, Date().timeIntervalSince(l.at) < 15 { dict.before = l.text }
            Task.detached { let b = Cursor.before(pid: pid); if let b { await MainActor.run { dict.before = b } } }
        }
        limit?.cancel()
        limit = Task { [weak self] in try? await Task.sleep(for: .seconds(20 * 60)); if !Task.isCancelled { self?.keys.reset(); self?.finish() } }
    }

    func cancel() {
        guard let c = current else { return }
        current = nil; limit?.cancel(); c.take.cancel()
        mic.stop(waitForLastWord: false) { _, _, _ in }
        recogniser.warm(live: liveWords)
        if case .listening = phase { phase = .idle }
        handsFree = false
    }

    func finish() {
        guard let c = current else { return }
        let released = CFAbsoluteTimeGetCurrent()
        current = nil; limit?.cancel(); phase = .finishing; handsFree = false
        if sounds { NSSound(named: "Pop")?.play() }
        mic.stop(waitForLastWord: true) { [weak self] secs, loudest, openMs in
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = Task<Void, Never> { @MainActor in await self?.deliver(c, released: released, seconds: secs, loudest: loudest, openMs: openMs) } } }
        }
    }

    private func deliver(_ c: Dictation, released: CFAbsoluteTime, seconds: Double, loudest: Float, openMs: Int) async {
        Log.note("released: \(String(format: "%.2f", seconds)) s of sound, loudest \(String(format: "%.4f", loudest)), mic opened in \(openMs) ms")
        defer { if current == nil { recogniser.warm(live: liveWords) } }
        if loudest < 0.0008 { c.take.cancel(); end(seconds > 0.2 ? "The microphone was silent" : "Nothing heard"); return }
        var raw = ""
        do { raw = try await c.take.finish() } catch { Log.note("speech model error: \(error)"); raw = c.take.lastLive }
        Log.note("text: \(raw.count) characters after \(Int((CFAbsoluteTimeGetCurrent() - released) * 1000)) ms")
        var text = cleaner().clean(raw)
        guard !text.isEmpty else { end("Nothing heard"); return }
        if c.tidy { text = (try? await Tidy.run(text)) ?? text }
        let fitted = Cleaner.fit(text, after: c.before)
        let ready = Int((CFAbsoluteTimeGetCurrent() - released) * 1000)
        let result = await paster.paste(fitted)
        Log.note("paste: \(result)")
        var wait = 0
        switch result {
        case .pasted(let ms):
            wait = ready + ms; end(nil)
            if let pid = c.app?.processIdentifier { lastPaste = (pid, String(text.suffix(12)), Date(), keys.typed) }
        case .leftOnClipboard: end("Nowhere to type. Press ⌘V where you want it")
        case .blockedByPasswordField: end("Password box in use. The text is on your clipboard")
        }
        UserDefaults.standard.set(["open": openMs, "ready": ready, "wait": wait], forKey: "lastTiming")
        if keep != .never { _ = try? store.add(raw: raw, text: text, app: c.app?.localizedName ?? "", seconds: seconds, waitMs: wait) }
        lastText = text; refresh()
    }
    @ObservationIgnored private var lastText = ""

    func copyLast() {
        let t = lastText.isEmpty ? (try? store.history(limit: 1).first?.text) ?? "" : lastText
        guard !t.isEmpty else { show("Nothing to copy yet"); return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); show("Copied")
    }
    func pasteLast() {
        let t = lastText.isEmpty ? (try? store.history(limit: 1).first?.text) ?? "" : lastText
        guard !t.isEmpty else { show("Nothing to paste yet"); return }
        Task {
            // Wait for Control to be let go, or the other app sees a different shortcut.
            for _ in 0..<100 where !CGEventSource.flagsState(.hidSystemState).intersection([.maskControl, .maskCommand]).isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            _ = await paster.paste(t)
        }
    }

    private func end(_ note: String?) { guard current == nil else { return }; if let note { show(note) } else { phase = .idle } }
    func show(_ s: String) {
        phase = .note(s); noteTask?.cancel()
        noteTask = Task { [weak self] in try? await Task.sleep(for: .seconds(2.4)); if !Task.isCancelled, case .note = self?.phase { self?.phase = .idle } }
    }

    func cleaner() -> Cleaner {
        let spell = self.spell
        return Cleaner(terms: terms, options: .init(removeFillers: removeFillers, spokenCommands: spokenCommands)) { w in
            spell.checkSpelling(of: w.lowercased(), startingAt: 0, language: "en_GB", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    // MARK: History and dictionary

    func refresh() {
        entries = (try? store.history(matching: search)) ?? []; terms = (try? store.terms()) ?? []; stats = (try? store.stats()) ?? Stats()
    }
    private func applyKeep() {
        if keep == .month { try? store.deleteHistory(before: Date(timeIntervalSinceNow: -30 * 86400)) }
        // Choosing "Never" stops saving. What is already there goes only when the owner presses Delete.
    }
    func correct(_ e: Entry, to new: String) -> [Learn.Lesson] {
        try? store.updateText(e.id, new); refresh()
        return Learn.lessons(from: e.text, to: new).filter { l in !terms.contains { $0.write == l.write && $0.heard.contains(l.heard) } }
    }
    func teach(_ write: String, heard: [String]) { try? store.teach(write, heard: heard); refresh() }
    /// True when every word is ordinary English, so replacing it everywhere could spoil normal sentences.
    func isRisky(_ heard: String) -> Bool { let c = cleaner(); let w = heard.split(separator: " ").map(String.init); return !w.isEmpty && w.allSatisfy { $0.count < 3 || c.isOrdinaryWord($0) } }
    static let flowFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite")
    var flowFound: Bool { FileManager.default.fileExists(atPath: Self.flowFile.path) }
    func importFlow() {
        do { let n = try store.importFlowDictionary(from: Self.flowFile); refresh(); notice = "Copied \(n) \(n == 1 ? "word" : "words") from Wispr Flow" } catch { notice = error.localizedDescription }
    }
}
