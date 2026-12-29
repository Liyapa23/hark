import ActivityKit
import AVFoundation
import HarkCore
import Observation
import SwiftUI
import UIKit

/// Everything the screens show, and the path from speaking to finished text.
@MainActor @Observable
final class Phone {
    static let shared = Phone()

    enum Keep: String, CaseIterable, Identifiable { case forever, month, never
        var id: String { rawValue }
        var name: String { switch self { case .forever: "Until I delete it"; case .month: "For 30 days"; case .never: "Never" } } }
    enum Ready: Int, CaseIterable, Identifiable { case five = 5, quarter = 15, hour = 60, always = 0
        var id: Int { rawValue }
        var name: String { switch self { case .five: "5 minutes"; case .quarter: "15 minutes"; case .hour: "1 hour"; case .always: "Until I stop it" } }
        var seconds: TimeInterval? { self == .always ? nil : Double(rawValue) * 60 } }
    enum Theme: String, CaseIterable, Identifiable { case system, light, dark
        var id: String { rawValue }
        var name: String { switch self { case .system: "Same as iPhone"; case .light: "Light"; case .dark: "Dark" } }
        var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } } }

    // Listening
    private(set) var phase = Status.Phase.off
    private(set) var source: Session.Source?
    private(set) var began: Date?
    private(set) var readyUntil: Date?
    private(set) var staysOpen = false
    private(set) var words = ""
    private(set) var level = 0.0
    private(set) var quiet = false          // listening, but no sound is arriving
    var showReturn = false                  // opened by the keyboard: show the way back
    var notice: String?

    // Setup
    private(set) var micAllowed = false
    private(set) var micRefused = false
    private(set) var modelReady = false
    private(set) var installing = false
    private(set) var modelProblem: String?
    /// False when this iPhone can never have the model, so no download is offered.
    private(set) var modelCanCome = true
    private(set) var keyboardOn = false
    private(set) var keyboardFull = false
    var isSetUp: Bool { micAllowed && modelReady && keyboardOn && keyboardFull }

    // What is kept
    private(set) var entries: [Entry] = []
    private(set) var terms: [Term] = []
    private(set) var snippets: [Snippet] = []
    private(set) var notes: [Note] = []
    private(set) var transforms: [HarkCore.Transform] = []
    private(set) var insights = Insights()
    /// From the saved figures, so it still counts when history is not kept.
    var wordsThisWeek: Int { (0..<7).reduce(0) { n, d in n + (insights.days[Store.day(Date(timeIntervalSinceNow: Double(-d) * 86400))] ?? 0) } }
    var search = "" { didSet { refresh() } }

    // Settings
    var style: Style { didSet { Common.style = style.rawValue } }
    var cleanup: Cleanup { didSet { d.set(cleanup.rawValue, forKey: "cleanup") } }
    var ready: Ready { didSet { d.set(ready.rawValue, forKey: "ready"); run(.keepFor(ready.seconds)) } }
    var keep: Keep { didSet { d.set(keep.rawValue, forKey: "keep"); applyKeep(); refresh() } }
    var theme: Theme { didSet { d.set(theme.rawValue, forKey: "theme") } }
    var sounds: Bool { didSet { d.set(sounds, forKey: "sounds") } }
    var haptics: Bool { didSet { Common.haptics = haptics } }
    var clicks: Bool { didSet { Common.clicks = clicks } }
    var autocorrect: Bool { didSet { Common.autocorrect = autocorrect } }

    @ObservationIgnored private let d = UserDefaults.standard
    @ObservationIgnored let store: Store
    @ObservationIgnored private let speech: SpeechMaker
    @ObservationIgnored private let ear = Ear()
    @ObservationIgnored private let chime = Chime()
    @ObservationIgnored private let wire = Wire.shared()
    @ObservationIgnored private let spell = UITextChecker()
    @ObservationIgnored private var session: Session
    @ObservationIgnored private var hearing: Hearing?
    @ObservationIgnored private var catching: Catch?
    @ObservationIgnored private var lastPut = Date.distantPast
    @ObservationIgnored private var lastText = ""
    @ObservationIgnored private var lastEntry: Int64?
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var activity: Activity<ListeningActivity>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var waiters: [CheckedContinuation<String, Error>] = []
    @ObservationIgnored private var busy = UIBackgroundTaskIdentifier.invalid
    /// The open note takes the text itself.
    @ObservationIgnored var intoNote: ((String) -> Void)?

    private init() {
        var maker: SpeechMaker = AppleSpeech()
        var folder = URL.applicationSupportDirectory.appendingPathComponent("Hark", isDirectory: true)
        #if DEBUG
        // The choice is remembered, because iOS drops launch arguments when the keyboard opens the app.
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-check-emoji") { EmojiInk.check() }
        if args.contains("-pretend") { d.set(true, forKey: "pretend") }
        if args.contains("-real") { d.set(false, forKey: "pretend"); d.set(false, forKey: "sample") }
        if args.contains("-sample") { d.set(true, forKey: "sample") }
        if d.bool(forKey: "pretend") { maker = PretendSpeech() }
        if d.bool(forKey: "sample") { folder = URL.applicationSupportDirectory.appendingPathComponent("Sample", isDirectory: true) }
        #endif
        speech = maker; ear.pretends = maker.pretends
        var trouble: String?
        do { store = try Store(folder: folder) } catch {
            trouble = "Your saved words could not be opened, so nothing new will be kept"
            store = try! Store(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        }
        style = Style(rawValue: Common.style) ?? .formal
        cleanup = Cleanup(rawValue: d.string(forKey: "cleanup") ?? "") ?? .light
        let r = Ready(rawValue: d.object(forKey: "ready") as? Int ?? 15) ?? .quarter
        ready = r; session = Session(keepFor: r.seconds)
        keep = Keep(rawValue: d.string(forKey: "keep") ?? "") ?? .forever
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        sounds = d.object(forKey: "sounds") as? Bool ?? false
        haptics = Common.haptics; clicks = Common.clicks; autocorrect = Common.autocorrect
        notice = trouble
        #if DEBUG
        if d.bool(forKey: "sample") { Sample.fill(store) }
        #endif
        rescue()
        ear.onLevel = { [weak self] l in DispatchQueue.main.async { MainActor.assumeIsolated { self?.hear(l) } } }
        ear.onLost = { [weak self] why in MainActor.assumeIsolated { self?.run(.micLost(why)) } }
        ear.onInterrupted = { [weak self] in MainActor.assumeIsolated { self?.run(.interrupted) } }
        ear.onResumed = { [weak self] in MainActor.assumeIsolated { self?.run(.resumed) } }
        wire?.watch(.ask) { [weak self] in MainActor.assumeIsolated { self?.answerAsks(opened: false) } }
        Desk.start = { [weak self] in try await self?.startFromOutside() }
        Desk.finish = { [weak self] in try await self?.finishFromOutside() ?? "" }
        Desk.closeMic = { [weak self] in self?.run(.stop) }
        Desk.isListening = { [weak self] in self?.phase == .listening }
        for old in Activity<ListeningActivity>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
        applyKeep(); refresh(); check(); put()
        loadModel()
    }

    // MARK: Setup

    /// Looks again at what the owner may have changed in Settings.
    func check() {
        let p = AVAudioApplication.shared.recordPermission
        micAllowed = p == .granted || speech.pretends; micRefused = p == .denied && !speech.pretends
        let boards = d.object(forKey: "AppleKeyboards") as? [String] ?? []
        keyboardOn = boards.contains((Bundle.main.bundleIdentifier ?? "") + ".keyboard") || Common.keyboardSeen != nil
        keyboardFull = Common.keyboardSeen != nil
        if let s = Style(rawValue: Common.style), s != style { style = s }
    }
    func askForMic() {
        if micRefused { openSettings(); return }
        Task { _ = await AVAudioApplication.requestRecordPermission(); check() }
    }
    func openSettings() { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
    @discardableResult func loadModel() -> Task<Void, Never> {
        if let loading { return loading }
        let t = Task {
            do { try await speech.load(); modelReady = true; modelProblem = nil } catch {
                modelReady = false; modelProblem = error.localizedDescription
                if case Recogniser.Problem.unavailable = error { modelCanCome = false } else { modelCanCome = true }
            }
            loading = nil
        }
        loading = t; return t
    }
    func installModel() {
        installing = true
        Task {
            defer { installing = false }
            do { try await speech.install() } catch { modelProblem = "The download did not finish. Check your internet and try again"; return }
            await loadModel().value
        }
    }

    // MARK: Listening

    func talk(_ s: Session.Source) {
        switch phase {
        case .listening: run(.finish(nil))
        case .working: break
        default:
            guard micAllowed else { askForMic(); return }
            run(.start(UUID(), s, board: nil, field: nil))
        }
    }
    func finish() { run(.finish(nil)) }
    /// Finished on Hark's own screen, so the keyboard is not there to take the text.
    func finishHere() { copyInstead = true; run(.finish(nil)) }
    @ObservationIgnored private var copyInstead = false
    func cancel() { run(.cancel(nil)) }
    func keepOpen() { if micAllowed { run(.keepOpen) } else { askForMic() } }
    func closeMic() { run(.stop) }

    /// The keyboard's requests. Old ones are dropped, so the microphone never opens because of something asked a while ago.
    func answerAsks(opened: Bool) {
        guard let wire else { return }
        // With the microphone closed only the link may start it. The signal can arrive just before the link, so it must not use the request up.
        for a in wire.takeAsks(leavingStarts: !opened && !session.micOpen) where Date().timeIntervalSince(a.at) < (opened ? 20 : 6) {
            switch a.kind {
            case .start:
                if let s = Style(rawValue: Common.style) { style = s }
                guard opened || session.micOpen else { continue }
                if opened { showReturn = true }
                guard micAllowed else { askForMic(); continue }
                run(.start(a.id, .keyboard, board: a.board, field: a.field))
            case .finish: run(.finish(a.id))
            case .cancel: run(.cancel(a.id))
            case .hidden: run(.hidden(a.id, board: a.board, field: a.field))
            case .back: run(.back(a.id, board: a.board, field: a.field))
            case .again:
                let t = lastText.isEmpty && keep != .never ? entries.first?.text ?? "" : lastText
                if !t.isEmpty { wire.put(Answer(id: a.id, text: t, at: .now)); wire.tap(.status) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { _ = wire.takeAnswer(a.id) }
            }
        }
    }

    private func startFromOutside() async throws {
        guard phase == .off || phase == .waiting else { return }
        guard micAllowed else { throw Desk.Trouble(s: "Open Hark and allow the microphone first") }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw Desk.Trouble(s: "Turn on Live Activities for Hark in Settings first") }
        run(.start(UUID(), .shortcut, board: nil, field: nil))
    }
    private func finishFromOutside() async throws -> String {
        guard phase == .listening || phase == .working else { return "" }
        return try await withCheckedThrowingContinuation { c in waiters.append(c); run(.finish(nil)) }
    }
    private func release(_ r: Result<String, Error>) { let w = waiters; waiters = []; w.forEach { $0.resume(with: r) } }

    private func run(_ e: Session.Event) {
        let todo = session.handle(e, now: .now)
        // The Live Activity has to be up before the microphone opens, or iOS stops a recording started from outside the app.
        sync()
        for t in todo { act(t) }
        if case .sound = e {} else { put() }
    }

    private func act(_ t: Session.Do) {
        switch t {
        case .openMic: ear.open()
        case .closeMic: ear.close()
        case .begin(let id):
            let c = Catch(); catching = c; ear.into = c; words = ""; level = 0; quiet = false
            if sounds { chime.start() }
            Task {
                if !modelReady { await loadModel().value }
                guard session.job?.id == id else { return }
                guard modelReady, let f = speech.format, let h = speech.take() else { run(.failed(id, modelProblem ?? "The speech model is not ready")); return }
                hearing = h
                h.begin { [weak self] s in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.session.job?.id == id, self?.phase == .listening { self?.words = s } } } }
                c.connect(h, format: f)
            }
        case .end(let id): Task { await write(id) }
        case .drop: copyInstead = false; hearing?.cancel(); clear(); release(.success(""))
        case .handOver(_, let text) where copyInstead: copyInstead = false; showReturn = false; act(.copy(text)); run(.collected)
        case .handOver(let id, let text): wire?.put(Answer(id: id, text: text, at: .now))
        case .withdraw: wire?.dropAnswer()
        case .save(let s, let text): save(s, text); release(.success(text))
        case .copy(let text): UIPasteboard.general.string = text; notice = "Copied. Paste it where you want it"
        case .note(let text): if let go = intoNote { go(text) } else { notice = "Saved in History" }
        case .say(let s): notice = s
        }
    }

    @ObservationIgnored private var pending: (raw: String, seconds: Double, wait: Int) = ("", 0, 0)

    /// Waits for the last word to arrive, then turns the sound into tidy text.
    private func write(_ id: UUID) async {
        holdAwake()
        let t0 = Date(), c = catching, had = c?.pieces ?? 0
        if sounds { chime.stop() }
        for _ in 0..<25 where session.micOpen && (c?.pieces ?? 0) <= had { try? await Task.sleep(for: .milliseconds(10)) }
        ear.into = nil; c?.flush(); level = 0
        guard let c, session.job?.id == id else { return }
        // Finished before the model had loaded: wait for it, the sound is safe in the catch.
        for _ in 0..<100 where hearing == nil && session.job?.id == id { try? await Task.sleep(for: .milliseconds(100)) }
        guard let h = hearing, session.job?.id == id else { return }
        if c.loudest < 0.0008 { run(.failed(id, c.seconds > 0.4 ? "The microphone heard nothing" : "Nothing heard")); return }
        var raw = ""
        do { raw = try await h.finish() } catch { raw = h.soFar }
        let text = await tidy(raw)
        guard session.job?.id == id else { return }
        pending = (raw, c.seconds, Int(Date().timeIntervalSince(t0) * 1000))
        clear()
        run(.text(id, text))
    }
    private func clear() { hearing = nil; catching = nil; ear.into = nil; words = ""; level = 0; quiet = false; speech.warm() }

    private func tidy(_ raw: String) async -> String {
        let c = cleaner(), first = c.prepare(raw)
        guard cleanup == .medium, Writer.problem == nil, first.split(separator: " ").count > 4 else { return c.complete(first) }
        // Rewording is a bonus. If it is slow, the plain version goes in.
        let better = await withTaskGroup(of: String?.self) { g in
            g.addTask { try? await Writer.tidy(first) }
            g.addTask { try? await Task.sleep(for: .seconds(8)); return nil }
            let r = await g.next() ?? nil; g.cancelAll(); return r
        }
        return c.complete(better ?? first)
    }
    private func save(_ s: Session.Source, _ text: String) {
        let from = switch s { case .keyboard: "Keyboard"; case .app: "Hark"; case .note: "Note"; case .shortcut: "Shortcut" }
        lastText = text
        if keep != .never { _ = try? store.add(raw: pending.raw, text: text, app: from, seconds: pending.seconds, waitMs: pending.wait) }
        try? store.count(words: text.split(whereSeparator: \.isWhitespace).count, seconds: pending.seconds, app: from, fixes: Store.fixes(raw: pending.raw, text: text))
        pending = ("", 0, 0); refresh()
    }
    /// If iOS closed Hark in the middle of a dictation, the words it had heard go to History.
    private func rescue() {
        guard let s = wire?.status(), s.phase == .listening || s.phase == .working, !s.words.isEmpty else { return }
        if keep != .never { _ = try? store.add(raw: s.words, text: cleaner(plain: true).clean(s.words), app: "Keyboard", seconds: 0, waitMs: 0) }
        notice = "Hark was closed while listening. What it heard is in History"
        wire?.dropAnswer()
    }

    private func hear(_ rms: Float) {
        guard phase == .listening else { return }
        level = max(heardLevel(rms), level * 0.75)
        if rms > 0.004 { run(.sound); quiet = false }
        else if let j = session.job, !j.heard, Date().timeIntervalSince(j.began) > 4 { quiet = true }
        if Date().timeIntervalSince(lastPut) > 0.1 { put() }
    }

    // MARK: Telling everyone else

    private func sync() {
        phase = session.phase; source = session.job?.source; began = session.job?.began
        staysOpen = session.staysOpen; readyUntil = session.ends
        let wants = session.job != nil || session.micOpen
        if wants, clock == nil {
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
            RunLoop.main.add(t, forMode: .common); clock = t
        } else if !wants { clock?.invalidate(); clock = nil; letGo() }
        if session.job == nil { wire?.dropHere() }
        showActivity(wants)
    }
    private func beat() {
        if session.job?.source == .keyboard, let h = wire?.here() { run(.here(h.id, board: h.board, at: h.at)) }
        run(.tick)
    }
    private func put() {
        lastPut = .now
        wire?.put(session.status(now: .now, level: level, words: words))
    }
    @ObservationIgnored private var shown: ListeningActivity.ContentState?
    @ObservationIgnored private var renewed = Date.distantPast
    private func showActivity(_ on: Bool) {
        var state: ListeningActivity.ContentState?
        if on {
            switch phase {
            case .listening: state = .init(phase: .listening, began: began)
            case .working: state = .init(phase: .working)
            default: state = .init(phase: .waiting, ends: readyUntil)
            }
        }
        // It is renewed every 15 seconds. If iOS closes Hark that stops, and the Live Activity says so after two minutes, the soonest iOS allows.
        guard state != shown || (state != nil && Date().timeIntervalSince(renewed) > 15) else { return }
        renewed = .now
        let changed = state?.phase != shown?.phase
        shown = state
        if let state {
            let c = ActivityContent(state: state, staleDate: .now + 120)
            if let activity { Task { await activity.update(c) } } else { activity = try? Activity.request(attributes: ListeningActivity(), content: c) }
        } else if let a = activity { activity = nil; Task { await a.end(nil, dismissalPolicy: .immediate) } }
        if changed { put() }
    }
    private func holdAwake() {
        letGo()
        busy = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.letGo() } }
    }
    private func letGo() { if busy != .invalid { UIApplication.shared.endBackgroundTask(busy); busy = .invalid } }

    // MARK: Words, history and notes

    func cleaner(plain: Bool = false) -> Cleaner {
        let spell = self.spell
        return Cleaner(terms: terms, snippets: snippets, options: .init(removeFillers: cleanup != .none, style: plain ? .formal : style)) { w in
            let l = w.lowercased()
            return spell.rangeOfMisspelledWord(in: l, range: NSRange(location: 0, length: (l as NSString).length), startingAt: 0, wrap: false, language: "en_GB").location == NSNotFound
        }
    }
    func refresh() {
        entries = (try? store.history(matching: search)) ?? []; terms = (try? store.terms()) ?? []; snippets = (try? store.snippets()) ?? []
        notes = (try? store.notes()) ?? []; transforms = (try? store.transforms()) ?? []
        insights = (try? store.insights()) ?? .init()
        Common.words = Array(Set(terms.flatMap { $0.write.split(whereSeparator: \.isWhitespace).map(String.init) }.filter { $0.count > 1 && $0.allSatisfy { $0.isLetter || $0 == "'" } })).sorted()
    }
    private func applyKeep() { if keep == .month { try? store.deleteHistory(before: Date(timeIntervalSinceNow: -30 * 86400)) } }
    func copy(_ s: String) { UIPasteboard.general.string = s; notice = "Copied"; tapFelt() }
    func tapFelt() { if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    func remove(_ e: Entry) { try? store.delete(e.id); if lastText == e.text { lastText = "" }; refresh() }
    func removeAll() { try? store.deleteHistory(); lastText = ""; refresh() }
    func correct(_ e: Entry, to new: String) -> [Learn.Lesson] {
        try? store.updateText(e.id, new); if lastText == e.text { lastText = new }; refresh()
        return Learn.lessons(from: e.text, to: new).filter { l in !terms.contains { $0.write == l.write && $0.heard.contains(l.heard) } }
    }
    func teach(_ write: String, heard: [String]) { try? store.teach(write, heard: heard); refresh() }
    /// True when every word is ordinary English, so changing it everywhere could spoil normal sentences.
    func isRisky(_ heard: String) -> Bool {
        let c = cleaner(), w = heard.split(separator: " ").map(String.init)
        return !w.isEmpty && w.allSatisfy { $0.count < 3 || c.isOrdinaryWord($0) }
    }
    /// Keeps the old wording beside the new, so it can be put back.
    func rewrite(_ e: Entry, to new: String) {
        try? store.updateText(e.id, new)
        var x = e; x.before = new
        try? store.swapRewrite(x); refresh()
    }
    func swap(_ e: Entry) { try? store.swapRewrite(e); refresh() }

    // MARK: Moving to and from the Mac

    private static var fileToSend: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Hark words and notes.hark") }
    /// The copy made for sharing holds notes, so it goes as soon as the share sheet closes.
    func dropFile() { try? FileManager.default.removeItem(at: Self.fileToSend) }
    func file() -> URL? {
        guard let data = try? store.export() else { return nil }
        let u = Self.fileToSend
        return (try? data.write(to: u, options: [.atomic, .completeFileProtection])) == nil ? nil : u
    }
    func bring(_ data: Data) {
        do {
            // The store counts everything in the file, so what is really new is worked out here.
            let w = Set(terms.map(\.write)), t = Set(snippets.map { $0.trigger + "\n" + $0.text }), o = Set(notes.map { $0.id + "\n" + $0.body })
            _ = try store.bring(in: data); refresh()
            let nw = terms.filter { !w.contains($0.write) }.count, nt = snippets.filter { !t.contains($0.trigger + "\n" + $0.text) }.count, no = notes.filter { !o.contains($0.id + "\n" + $0.body) }.count
            notice = nw + nt + no == 0 ? "You already had everything in that file" : "Added \(count(nw, "word")), \(count(nt, "snippet")) and \(count(no, "note"))"
        } catch { notice = error.localizedDescription }
    }
    /// What to say when rewording fails. The system's own wording is for developers, so it is not shown.
    static func rewordingFailed(_ e: Error) -> String {
        (e as? Writer.Trouble)?.localizedDescription.replacingOccurrences(of: "System Settings", with: "Settings") ?? "That could not be reworded. Your text has not changed"
    }
    static var writerProblem: String? { Writer.problem?.replacingOccurrences(of: "System Settings", with: "Settings") }
}

func count(_ n: Int, _ w: String) -> String { "\(n.formatted()) \(n == 1 ? w : w + "s")" }
