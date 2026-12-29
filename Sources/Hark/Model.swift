import AppKit
import ApplicationServices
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
    enum Phase: Equatable { case idle, listening, finishing, working(String), cancelled, rewritten, note(String) }
    enum Keep: String, CaseIterable, Identifiable { case forever, month, day, never
        var id: String { rawValue }
        var name: String { switch self { case .forever: "Until I delete it"; case .month: "For 30 days"; case .day: "For 24 hours"; case .never: "Never" } } }

    // What the bar shows
    var phase: Phase = .idle
    var words = ""
    var level: Float = 0
    var handsFree = false
    var tidying = false
    var commanding = false
    var minuteLeft = false
    var barHiddenUntil: Date?
    /// The last rewrite, for "See changes".
    struct Rewrite: Equatable { var name: String, before: String, after: String }
    var rewrite: Rewrite?

    // What the window shows
    var entries: [Entry] = []
    var terms: [Term] = []
    var stats = Stats()
    var snippets: [Snippet] = []
    var transforms: [Transform] = []
    var notes: [Note] = []
    var insights = Insights()
    struct Hint: Codable, Hashable { var write: String, heard: String }
    var hints: [Hint] = [] { didSet { d.set(try? JSONEncoder().encode(hints), forKey: "hints") } }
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
    var cleanup: Cleanup { didSet { d.set(cleanup.rawValue, forKey: "cleanup") } }
    var styles: [Place: Style] { didSet { d.set(Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "styles") } }
    var button: TalkButton { didSet { d.set(button.rawValue, forKey: "button"); keys.button = button } }
    var shortcuts: [Job: Shortcut] { didSet { d.set(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })), forKey: "shortcuts"); keys.shortcuts = shortcuts } }
    var showBar: Bool { didSet { d.set(showBar, forKey: "showBar"); barHiddenUntil = nil } }
    var barEdge: BarEdge { didSet { d.set(barEdge.rawValue, forKey: "barEdge") } }
    var keepSound: Bool { didSet { d.set(keepSound, forKey: "keepSound") } }
    var noticeFixes: Bool { didSet { d.set(noticeFixes, forKey: "noticeFixes") } }
    var afterEvery: String { didSet { d.set(afterEvery, forKey: "afterEvery") } }
    var theme: Theme { didSet { d.set(theme.rawValue, forKey: "theme"); theme.apply() } }
    enum Theme: String, CaseIterable, Identifiable { case system, light, dark
        var id: String { rawValue }
        var name: String { switch self { case .system: "Same as the Mac"; case .light: "Light"; case .dark: "Dark" } }
        @MainActor func apply() { NSApp?.appearance = self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) } }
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
    @ObservationIgnored var openNotes: () -> Void = {}
    @ObservationIgnored var showChanges: () -> Void = {}
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobNumber = 0
    @ObservationIgnored private(set) var meetings: MeetingRecorder!
    @ObservationIgnored private var dropped: (c: Dictation, seconds: Double, loudest: Float, openMs: Int)?
    @ObservationIgnored private var watching: (el: AXUIElement, was: String, said: String)?
    @ObservationIgnored private var watchTask: Task<Void, Never>?

    /// What one dictation needs to know from start to finish.
    final class Dictation {
        let take: Take, app: NSRunningApplication?
        var before: String?, tidy = false, command = false, sound: SoundFile?, title = ""
        var place: Place? { Place.of(bundle: app?.bundleIdentifier ?? "", title: title) }
        init(take: Take, app: NSRunningApplication?) { self.take = take; self.app = app }
    }

    init(store: Store, defaults: UserDefaults = .standard, paster: Paster? = nil) {
        self.store = store; d = defaults; self.paster = paster ?? Paster()
        d.register(defaults: ["liveWords": true, "spokenCommands": true, "sounds": true, "showBar": true, "noticeFixes": true])
        let k = TalkKey(rawValue: d.string(forKey: "talkKey") ?? "") ?? .fn
        talkKey = k; keys = Keys(key: k)
        micUID = d.string(forKey: "mic") ?? ""
        liveWords = d.bool(forKey: "liveWords"); cleanup = Cleanup(rawValue: d.string(forKey: "cleanup") ?? "") ?? (d.object(forKey: "removeFillers") as? Bool == false ? .none : .light)
        let st = d.dictionary(forKey: "styles") as? [String: String] ?? [:]
        styles = Dictionary(uniqueKeysWithValues: Place.allCases.map { ($0, Style(rawValue: st[$0.rawValue] ?? "") ?? .formal) })
        button = TalkButton(rawValue: d.integer(forKey: "button")) ?? .none
        showBar = d.bool(forKey: "showBar"); barEdge = BarEdge(rawValue: d.string(forKey: "barEdge") ?? "") ?? .bottom
        let sc = d.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? [:]
        shortcuts = Dictionary(uniqueKeysWithValues: Job.allCases.map { ($0, sc[$0.rawValue] ?? $0.usual) })
        keepSound = d.bool(forKey: "keepSound"); noticeFixes = d.bool(forKey: "noticeFixes"); afterEvery = d.string(forKey: "afterEvery") ?? ""
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        hints = d.data(forKey: "hints").flatMap { try? JSONDecoder().decode([Hint].self, from: $0) } ?? []
        spokenCommands = d.bool(forKey: "spokenCommands"); sounds = d.bool(forKey: "sounds")
        keep = Keep(rawValue: d.string(forKey: "keep") ?? "") ?? .forever
        startsAtLogin = SMAppService.mainApp.status == .enabled
        mic.deviceUID = micUID.isEmpty ? nil : micUID
        keys.onAction = { [weak self] a in MainActor.assumeIsolated { self?.act(a) } }
        keys.onPasteLast = { [weak self] in MainActor.assumeIsolated { self?.pasteLast() } }
        keys.onCopyLast = { [weak self] in MainActor.assumeIsolated { self?.copyLast() } }
        keys.button = button; keys.shortcuts = shortcuts
        keys.onTransform = { [weak self] n in MainActor.assumeIsolated { self?.transform(slot: n) } }
        keys.onNotes = { [weak self] in MainActor.assumeIsolated { self?.openNotes() } }
        keys.onEscape = { [weak self] in MainActor.assumeIsolated { self?.stopJob() } }
        mic.onLost = { [weak self] why in DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(why); self?.finish() } } }
        meetings = MeetingRecorder(store: store, micUID: { [weak self] in (self?.micUID).flatMap { $0.isEmpty ? nil : $0 } }, tidy: { [weak self] in self?.cleaner(spoken: false).clean($0) ?? $0 })
        applyKeep(); refresh(); theme.apply()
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
        case .command: if current != nil { current?.command = true; commanding = true }
        case .tidy: if current != nil { if let p = Writer.problem { notice = p } else { current?.tidy = true; tidying = true } }
        }
    }

    func start() {
        guard micAllowed, modelReady, let format = recogniser.format, let take = recogniser.take(live: liveWords) else {
            Log.note("cannot start: mic \(micAllowed), model \(modelReady), format \(recogniser.format != nil)")
            keys.reset(); show(modelReady ? "Allow the microphone first" : "Still loading, one moment"); if !micAllowed { openWindow() }; return
        }
        let app = NSWorkspace.shared.frontmostApplication
        stopJob(quietly: true); dropped?.c.take.cancel(); dropped?.c.sound?.discard(); dropped = nil
        let dict = Dictation(take: take, app: app)
        if keepSound { dict.sound = SoundFile(format: format) }
        current = dict; words = ""; level = 0; handsFree = false; tidying = false; commanding = false; minuteLeft = false; noteTask?.cancel(); phase = .listening
        take.begin { [weak self] s in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.current === dict { self?.words = s } } } }
        mic.start(format: format, level: { [weak self] l in DispatchQueue.main.async { MainActor.assumeIsolated { if let self { self.level = max(l, self.level * 0.8) } } } },
                  sink: { [sound = dict.sound] in take.feed($0); sound?.write($0) },
                  failed: { [weak self] e in DispatchQueue.main.async { MainActor.assumeIsolated { Log.note("mic failed: \(e.localizedDescription)"); self?.keys.reset(); self?.cancel(); self?.show(e.localizedDescription) } } })
        if sounds { NSSound(named: "Tink")?.play() }
        paster.remember(); lookForFixes()   // after the microphone, so it never delays the start
        if let pid = app?.processIdentifier {
            if let l = lastPaste, l.app == pid, l.typed == keys.typed, Date().timeIntervalSince(l.at) < 15 { dict.before = l.text }
            Task.detached {
                let b = Cursor.before(pid: pid), t = Cursor.title(pid: pid)
                await MainActor.run { if let b { dict.before = b }; dict.title = t }
            }
        }
        limit?.cancel()
        limit = Task { [weak self] in try? await Task.sleep(for: .seconds(19 * 60)); if !Task.isCancelled { self?.minuteLeft = true }; try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled { self?.keys.reset(); self?.finish() } }
    }

    func cancel() {
        guard let c = current else { return }
        current = nil; limit?.cancel()
        if case .listening = phase { phase = .idle }
        handsFree = false
        // Kept for a few seconds, in case it was cancelled by accident.
        mic.stop(waitForLastWord: false) { [weak self] secs, loudest, openMs in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.current == nil, secs > 0.7, loudest >= 0.0008 else { c.take.cancel(); c.sound?.discard(); return }
                self.dropped = (c, secs, loudest, openMs); self.phase = .cancelled; self.noteTask?.cancel()
                self.noteTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(6)); guard !Task.isCancelled, let self, self.dropped?.c === c else { return }
                    c.take.cancel(); c.sound?.discard(); self.dropped = nil; if self.phase == .cancelled { self.phase = .idle }
                }
            } }
        }
        recogniser.warm(live: liveWords)
    }
    /// "Undo" on the bar, after a cancel.
    func undoCancel() {
        guard let x = dropped else { return }
        dropped = nil; noteTask?.cancel(); phase = .finishing
        Task { await deliver(x.c, released: CFAbsoluteTimeGetCurrent(), seconds: x.seconds, loudest: x.loudest, openMs: x.openMs) }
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
        c.sound?.close()
        if loudest < 0.0008 { c.take.cancel(); c.sound?.discard(); end(seconds > 0.2 ? "The microphone was silent" : "Nothing heard"); return }
        var raw = ""
        do { raw = try await c.take.finish() } catch { Log.note("speech model error: \(error)"); raw = c.take.lastLive }
        Log.note("text: \(raw.count) characters after \(Int((CFAbsoluteTimeGetCurrent() - released) * 1000)) ms")
        if c.command { c.sound?.discard(); command(cleaner().clean(raw), in: c); return }
        let place = c.place, clean = cleaner(for: place)
        let prepared = cleanup == .none ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : clean.prepare(raw)
        var text = clean.complete(prepared), before: String?
        guard !text.isEmpty else { c.sound?.discard(); end("Nothing heard"); return }
        // Never for AI chats and code editors, unless it was asked for with Shift.
        let extra = place == nil ? nil : transforms.first { $0.id == afterEvery }
        if Writer.problem == nil, prepared.split(separator: " ").count > 3, c.tidy || extra != nil || (place != nil && cleanup == .medium) {
            if current == nil { phase = .working("Tidying") }
            let done = await Self.within(seconds: 10) { if let extra { try await Writer.run(extra, on: prepared) } else { try await Writer.tidy(prepared) } }
            if let done, !done.isEmpty, done != prepared { before = text; text = clean.complete(done) }
        }
        let fitted = Cleaner.fit(text, after: c.before)
        let ready = Int((CFAbsoluteTimeGetCurrent() - released) * 1000)
        let result = await paster.paste(fitted)
        Log.note("paste: \(result)")
        var wait = 0
        switch result {
        case .pasted(let ms):
            wait = ready + ms; end(nil)
            if let pid = c.app?.processIdentifier { lastPaste = (pid, String(text.suffix(12)), Date(), keys.typed); watch(pid, said: text) }
        case .leftOnClipboard: end("Nowhere to type. Press ⌘V where you want it")
        case .blockedByPasswordField: end("Password box in use. The text is on your clipboard")
        }
        UserDefaults.standard.set(["open": openMs, "ready": ready, "wait": wait], forKey: "lastTiming")
        let name = c.app?.localizedName ?? ""
        try? store.count(words: text.split(whereSeparator: \.isWhitespace).count, seconds: seconds, app: name, fixes: Store.fixes(raw: raw, text: before ?? text))
        if keep != .never { _ = try? store.add(raw: raw, text: text, app: name, seconds: seconds, waitMs: wait, before: before, sound: c.sound?.name) } else { c.sound?.discard() }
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
            await keysUp()
            _ = await paster.paste(t)
        }
    }

    private func end(_ note: String?) { guard current == nil else { return }; if let note { show(note) } else { phase = .idle } }
    func show(_ s: String) {
        phase = .note(s); noteTask?.cancel()
        noteTask = Task { [weak self] in try? await Task.sleep(for: .seconds(2.4)); if !Task.isCancelled, case .note = self?.phase { self?.phase = .idle } }
    }

    /// Gives up after a while, so a slow rewrite can never hold up the plain text.
    private static func within(seconds: Double, _ work: @escaping @Sendable () async throws -> String) async -> String? {
        await withTaskGroup(of: String?.self) { g in
            g.addTask { try? await work() }
            g.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            defer { g.cancelAll() }
            return await g.next() ?? nil
        }
    }

    // MARK: Command mode and transforms

    private func command(_ wish: String, in c: Dictation) {
        guard !wish.isEmpty else { end("Nothing heard"); return }
        // "Search for train times to Leeds" opens the browser. It is the only thing here that leaves the Mac, and only when asked.
        if let q = Command.search(in: wish) {
            var u = URLComponents(string: "https://www.google.com/search")!; u.queryItems = [URLQueryItem(name: "q", value: q)]
            if let url = u.url { NSWorkspace.shared.open(url) }; end(nil); return
        }
        rewrite(named: "Command", in: c.app) { selected in if let selected { try await Writer.edit(selected, wish) } else { try await Writer.write(wish) } }
    }
    func transform(slot: Int) {
        guard let t = transforms.first(where: { $0.slot == slot }), current == nil, job == nil else { return }
        rewrite(named: t.name, in: NSWorkspace.shared.frontmostApplication) { selected in
            guard let selected else { throw Writer.Trouble("Select some text first") }
            return try await Writer.run(t, on: selected)
        }
    }
    private func rewrite(named name: String, in app: NSRunningApplication?, _ work: @escaping @Sendable (String?) async throws -> String) {
        if let p = Writer.problem { show(p); return }
        noteTask?.cancel(); phase = .working(name == "Command" ? "Writing" : name); keys.wantsEscape = true
        jobNumber += 1; let mine = jobNumber
        job = Task {
            defer { if jobNumber == mine { job = nil; keys.wantsEscape = false } }
            do {
                await keysUp()
                var selected = app.flatMap { Cursor.selected(pid: $0.processIdentifier) }
                // An app that says "nothing is selected" is believed in command mode: pressing Copy in a code editor would take the whole line.
                if selected == nil || (selected == "" && name != "Command") { selected = await paster.copySelection() }
                if (selected ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { selected = nil }
                let out = try await work(selected)
                try Task.checkCancellation()
                guard !out.isEmpty else { throw Writer.Trouble("Nothing came back. Try saying it another way") }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier else { paster.leave(out); lastText = out; show("You switched app. The new text is on your clipboard"); return }
                rewrite = Rewrite(name: name, before: selected ?? "", after: out); lastText = out
                switch await paster.paste(out) {
                case .pasted: if selected == nil { phase = .idle } else { phase = .rewritten; settle(after: 6) }
                case .leftOnClipboard: show("Nowhere to type. Press ⌘V where you want it")
                case .blockedByPasswordField: show("Password box in use. The text is on your clipboard")
                }
            } catch { guard jobNumber == mine, !Task.isCancelled else { return }; Log.note("rewrite failed: \(type(of: error))"); show((error as? Writer.Trouble)?.errorDescription ?? "Apple's writing model could not do that") }
        }
    }
    func stopJob(quietly: Bool = false) { guard let job else { return }; job.cancel(); jobNumber += 1; self.job = nil; keys.wantsEscape = false; if !quietly { show("Stopped") } }
    private func settle(after s: Double) { noteTask?.cancel(); noteTask = Task { [weak self] in try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled, self?.phase == .rewritten { self?.phase = .idle } } }
    /// Waits for Control, Option and Command to be let go, or the other app sees a different shortcut.
    private func keysUp() async { for _ in 0..<150 where !CGEventSource.flagsState(.hidSystemState).intersection([.maskControl, .maskCommand, .maskAlternate]).isEmpty { try? await Task.sleep(for: .milliseconds(10)) } }

    // MARK: Learning from corrections

    /// Remembers the text box as it was just after pasting. Only in memory, only until it has been compared once.
    private func watch(_ pid: pid_t, said: String) {
        watchTask?.cancel(); watching = nil; guard noticeFixes else { return }
        watchTask = Task {
            try? await Task.sleep(for: .milliseconds(500)); guard !Task.isCancelled else { return }
            let r: (AXUIElement, String)? = await Task.detached { Cursor.box(pid: pid).flatMap { el in Cursor.text(el, kAXValueAttribute).map { (el, $0) } } }.value
            guard let r, r.1.count < 8000, r.1.contains(said) else { return }
            watching = (r.0, r.1, said)
            try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { lookForFixes() }
        }
    }
    private func lookForFixes() {
        guard let w = watching else { return }
        watching = nil; watchTask?.cancel()
        Task { if let now = await Task.detached(operation: { Cursor.text(w.el, kAXValueAttribute) }).value { compare(w.was, now, said: w.said) } }
    }
    private func compare(_ was: String, _ now: String, said: String) {
        guard now != was, now.count < 8000 else { return }
        let c = cleaner()
        for l in Learn.lessons(from: was, to: now) where said.contains(l.heard) && Learn.looksLikeName(l, ordinary: c.isOrdinaryWord) {
            let h = Hint(write: l.write, heard: l.heard)
            if !hints.contains(h), !terms.contains(where: { $0.write == l.write && $0.heard.contains(l.heard) }) { hints.append(h); if hints.count > 20 { hints.removeFirst() } }
        }
    }

    // MARK: History extras

    func again(_ e: Entry) {
        guard let s = e.sound else { return }
        Task {
            do { let raw = try await SoundFile.read(s, with: recogniser), t = cleaner().clean(raw); guard !t.isEmpty else { notice = "Nothing heard in that recording"; return }
                try store.updateText(e.id, t); refresh(); notice = "Done again from the recording" } catch { notice = "That recording could not be read" }
            recogniser.warm(live: liveWords)
        }
    }
    func delete(_ e: Entry) { if let s = e.sound { try? FileManager.default.removeItem(at: SoundFile.url(s)) }; try? store.delete(e.id); refresh() }
    func deleteAll() { for e in (try? store.history(limit: 1_000_000)) ?? [] { if let s = e.sound { try? FileManager.default.removeItem(at: SoundFile.url(s)) } }; try? store.deleteHistory(); refresh() }
    func undoRewrite(_ e: Entry) { try? store.swapRewrite(e); refresh() }

    /// Runs a transform on text inside Hark's own windows.
    func run(_ t: Transform, on text: String) async -> String? {
        if let p = Writer.problem { notice = p; return nil }
        do { return try await Writer.run(t, on: text) } catch { notice = (error as? Writer.Trouble)?.errorDescription ?? "Apple's writing model could not do that"; return nil }
    }

    func bringIn(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do { let n = try store.bring(in: Data(contentsOf: url)); refresh(); notice = n.words + n.snippets + n.notes == 0 ? "You already have everything in that file" : "Added \(n.words) words, \(n.snippets) snippets and \(n.notes) notes" } catch { notice = error.localizedDescription }
    }
    func fileToSend() -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Hark words and notes.hark")
        do { try store.export().write(to: u, options: .atomic); return u } catch { notice = error.localizedDescription; return nil }
    }

    /// With a place, the style for that kind of app. Without one, plain formal text.
    func cleaner(for place: Place? = nil, spoken: Bool = true) -> Cleaner {
        let spell = self.spell
        return Cleaner(terms: terms, snippets: spoken ? snippets : [], options: .init(removeFillers: cleanup != .none, spokenCommands: spoken && spokenCommands, style: place.flatMap { styles[$0] } ?? .formal)) { w in
            spell.checkSpelling(of: w.lowercased(), startingAt: 0, language: "en_GB", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    // MARK: History and dictionary

    func refresh() {
        entries = (try? store.history(matching: search)) ?? []; terms = (try? store.terms()) ?? []; stats = (try? store.stats()) ?? Stats()
        snippets = (try? store.snippets()) ?? []; transforms = (try? store.transforms()) ?? []; notes = (try? store.notes()) ?? []; insights = (try? store.insights()) ?? Insights()
        keys.slots = Set(transforms.map(\.slot))
    }
    /// At launch, when the setting changes, and every hour.
    func applyKeep() {
        let days = keep == .month ? 30.0 : keep == .day ? 1 : nil
        if let days { try? store.deleteHistory(before: Date(timeIntervalSinceNow: -days * 86400)) }
        SoundFile.tidy(keeping: Set(((try? store.history(limit: 1_000_000)) ?? []).compactMap(\.sound)))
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
