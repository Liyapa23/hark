import Foundation

/// What the keyboard asks the app to do. The keyboard cannot use the microphone, so the app does it.
struct Ask: Codable, Equatable {
    enum Kind: String, Codable { case start, finish, cancel, hidden, back, again }
    var id: UUID
    var kind: Kind
    var at: Date
    /// Which keyboard is asking, and which text box it is in.
    var board: UUID?
    var field: String?
}

/// What the app last said about itself. `beat` is refreshed all the time, so an old one means the app has gone.
struct Status: Codable, Equatable {
    enum Phase: String, Codable { case off, waiting, listening, working }
    /// How the last request ended. No note means it went well or was cancelled.
    struct Ending: Codable, Equatable { var id: UUID; var note: String? }

    var phase = Phase.off
    var id: UUID?
    var beat = Date.distantPast
    var began: Date?
    var ends: Date?
    var level = 0.0
    var words = ""
    var forKeyboard = false
    var away: Date?
    /// When the keyboard was last known to be on screen.
    var seen: Date?
    var field: String?
    var last: Ending?

    static let stale: TimeInterval = 5
    func isAlive(_ now: Date) -> Bool { phase != .off && now.timeIntervalSince(beat) < Self.stale }
}

/// The keyboard's own heartbeat while it is listening. iOS can end a keyboard the instant it is put away,
/// before it can say so, and then these simply stop.
struct Here: Codable, Equatable { var id: UUID; var board: UUID; var at: Date }

/// The finished text. It is read once, then the file is gone.
struct Answer: Codable, Equatable { var id: UUID; var text: String; var at: Date }

/// The small shared folder the app and the keyboard both see, and the taps on the shoulder between them.
final class Wire {
    let folder: URL
    let name: String
    private var watching: [Watcher] = []

    init(folder: URL, name: String) {
        self.folder = folder; self.name = name
        try? FileManager.default.createDirectory(at: asks, withIntermediateDirectories: true)
        var f = folder, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
    }

    static let group = Bundle.main.object(forInfoDictionaryKey: "HarkGroup") as? String ?? ""
    /// Nil when the shared folder is out of reach, as it is for a keyboard without Full Access.
    static func shared() -> Wire? {
        guard !group.isEmpty, let c = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return Wire(folder: c.appendingPathComponent("Talk", isDirectory: true), name: group)
    }

    private var asks: URL { folder.appendingPathComponent("asks", isDirectory: true) }
    private var statusFile: URL { folder.appendingPathComponent("status.json") }
    private var answerFile: URL { folder.appendingPathComponent("answer.json") }
    private var hereFile: URL { folder.appendingPathComponent("here.json") }

    // MARK: Keyboard to app
    func send(_ a: Ask) {
        // The time comes first in the name, so they are read in the order they were sent.
        let n = String(format: "%018.6f-%@.json", a.at.timeIntervalSinceReferenceDate, UUID().uuidString)
        write(a, to: asks.appendingPathComponent(n)); tap(.ask)
    }
    func put(_ h: Here) { write(h, to: hereFile) }
    func here() -> Here? { read(Here.self, from: hereFile) }
    func dropHere() { try? FileManager.default.removeItem(at: hereFile) }
    /// Every waiting request, oldest first. Each is handed out once.
    /// `leavingStarts` leaves a request to listen where it is, for the link that is about to open the app.
    func takeAsks(leavingStarts: Bool = false) -> [Ask] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: asks, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { f in
            let a = read(Ask.self, from: f)
            if leavingStarts, a?.kind == .start { return nil }
            try? FileManager.default.removeItem(at: f)
            return a
        }
    }

    // MARK: App to keyboard
    func put(_ s: Status) { write(s, to: statusFile); tap(.status) }
    func status() -> Status? { read(Status.self, from: statusFile) }
    func put(_ a: Answer) { write(a, to: answerFile) }
    func takeAnswer(_ id: UUID) -> Answer? {
        guard let a = read(Answer.self, from: answerFile), a.id == id else { return nil }
        dropAnswer(); return a
    }
    func dropAnswer() { try? FileManager.default.removeItem(at: answerFile) }

    private func write<T: Encodable>(_ v: T, to f: URL) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: f, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private func read<T: Decodable>(_ t: T.Type, from f: URL) -> T? {
        guard let d = try? Data(contentsOf: f) else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }

    // MARK: Taps on the shoulder. They carry no content, only "look now".
    enum Signal: String { case ask, status }
    private func center() -> CFNotificationCenter { CFNotificationCenterGetDarwinNotifyCenter() }
    func tap(_ s: Signal) {
        CFNotificationCenterPostNotification(center(), CFNotificationName("\(name).\(s.rawValue)" as CFString), nil, nil, true)
    }
    private final class Watcher { let go: () -> Void; init(_ g: @escaping () -> Void) { go = g } }
    /// `go` runs on the main thread.
    func watch(_ s: Signal, _ go: @escaping () -> Void) {
        let w = Watcher(go); watching.append(w)
        CFNotificationCenterAddObserver(center(), Unmanaged.passUnretained(w).toOpaque(), { _, me, _, _, _ in
            guard let me else { return }
            Unmanaged<Watcher>.fromOpaque(me).takeUnretainedValue().go()
        }, "\(name).\(s.rawValue)" as CFString, nil, .deliverImmediately)
    }
    func stopWatching() {
        for w in watching { CFNotificationCenterRemoveEveryObserver(center(), Unmanaged.passUnretained(w).toOpaque()) }
        watching = []
    }
    deinit { stopWatching() }
}

/// The few settings the app and the keyboard share.
enum Common {
    static var box: UserDefaults { UserDefaults(suiteName: Wire.group) ?? .standard }
    static var style: String { get { box.string(forKey: "style") ?? "formal" } set { box.set(newValue, forKey: "style") } }
    static var haptics: Bool { get { box.object(forKey: "haptics") as? Bool ?? true } set { box.set(newValue, forKey: "haptics") } }
    static var clicks: Bool { get { box.object(forKey: "clicks") as? Bool ?? true } set { box.set(newValue, forKey: "clicks") } }
    static var autocorrect: Bool { get { box.object(forKey: "autocorrect") as? Bool ?? true } set { box.set(newValue, forKey: "autocorrect") } }
    /// The owner's dictionary, so the keyboard spells those words their way.
    static var words: [String] { get { box.stringArray(forKey: "words") ?? [] } set { if newValue != words { box.set(newValue, forKey: "words") } } }
    /// How often each word was put back after a correction.
    static var putBack: [String: Int] { get { box.dictionary(forKey: "putBack") as? [String: Int] ?? [:] } set { box.set(newValue, forKey: "putBack") } }
    /// The keyboard sets this each time it opens with Full Access, so the app can tick off the setup step.
    static var keyboardSeen: Date? { get { box.object(forKey: "keyboardSeen") as? Date } set { box.set(newValue, forKey: "keyboardSeen") } }
}
