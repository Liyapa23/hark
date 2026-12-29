import Foundation
import SQLite3

public struct Note: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: String; public var body: String; public var made: Date; public var edited: Date; public var pinned: Bool
    public init(id: String = UUID().uuidString, body: String = "", made: Date = Date(), edited: Date = Date(), pinned: Bool = false) { self.id = id; self.body = body; self.made = made; self.edited = edited; self.pinned = pinned }
    public var title: String { body.split(separator: "\n").first.map { String($0.prefix(100)) } ?? "New note" }
}

/// A rewrite the owner can run on selected text. `slot` is the number key used with Option.
public struct Transform: Identifiable, Equatable, Hashable, Codable, Sendable {
    public static let most = 10
    public var id: String; public var name: String; public var prompt: String; public var slot: Int
    public init(id: String = UUID().uuidString, name: String, prompt: String, slot: Int) { self.id = id; self.name = name; self.prompt = prompt; self.slot = slot }
    public static let builtIn = [
        Transform(id: "polish", name: "Polish", prompt: "Make this clear, concise and easy to read. Fix grammar, reorder where it helps, and keep the writer's own tone.", slot: 1),
        Transform(id: "prompt", name: "Prompt for an AI", prompt: "Turn these loose thoughts into a clear brief for an AI assistant: the goal first, then the background, what is wanted, and any limits. Add nothing that was not said.", slot: 2)]
}

public struct Insights: Equatable, Sendable {
    public var words = 0, dictations = 0, fixes = 0, seconds = 0.0, streak = 0, longestStreak = 0
    public var days: [String: Int] = [:], apps: [(name: String, words: Int)] = []
    public var wordsPerMinute: Int { seconds > 5 ? Int(Double(words) / (seconds / 60)) : 0 }
    public static func == (a: Insights, b: Insights) -> Bool { a.words == b.words && a.dictations == b.dictations && a.fixes == b.fixes && a.days == b.days }
    public init() {}
}

/// What moves between the Mac and the iPhone, as one file sent by AirDrop.
public struct HarkFile: Codable, Sendable {
    public struct Word: Codable, Sendable { public var write: String; public var heard: [String] }
    public var version: Int
    public var words: [Word]
    public var snippets: [Snippet]
    public var transforms: [Transform]
    public var notes: [Note]
}

extension Store {
    func makeMore() throws {
        try makeMeetings()
        try run("CREATE TABLE IF NOT EXISTS snippets(id INTEGER PRIMARY KEY, trigger TEXT NOT NULL UNIQUE COLLATE NOCASE, text TEXT NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, body TEXT NOT NULL, made REAL NOT NULL, edited REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0)")
        let fresh = try rows("SELECT 1 FROM sqlite_master WHERE name='transforms'", []) { _ in 1 }.isEmpty
        try run("CREATE TABLE IF NOT EXISTS transforms(id TEXT PRIMARY KEY, name TEXT NOT NULL, prompt TEXT NOT NULL, slot INTEGER NOT NULL)")
        if fresh { for t in Transform.builtIn { try save(t) } }
        // Counts only, never words, so the figures survive clearing the history.
        let empty = try rows("SELECT 1 FROM sqlite_master WHERE name='usage'", []) { _ in 1 }.isEmpty
        try run("CREATE TABLE IF NOT EXISTS usage(day TEXT NOT NULL, app TEXT NOT NULL, words INTEGER NOT NULL, seconds REAL NOT NULL, count INTEGER NOT NULL, fixes INTEGER NOT NULL, PRIMARY KEY(day,app))")
        if empty { for e in try history(limit: 1_000_000) { try count(words: e.words, seconds: e.seconds, app: e.app, fixes: Self.fixes(raw: e.raw, text: e.text), at: e.at) } }
    }

    // MARK: Snippets
    public func snippets() throws -> [Snippet] { try rows("SELECT id,trigger,text FROM snippets ORDER BY trigger COLLATE NOCASE", []) { Snippet(id: sqlite3_column_int64($0, 0), trigger: Self.str($0, 1), text: Self.str($0, 2)) } }
    /// Adds one, or changes the text of one that has the same phrase.
    public func save(_ s: Snippet) throws {
        let t = s.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !s.text.isEmpty else { throw Failure(message: "A snippet needs a phrase and some text") }
        guard t.count <= Snippet.longestTrigger, s.text.count <= Snippet.longestText else { throw Failure(message: "Keep the phrase under \(Snippet.longestTrigger) characters and the text under \(Snippet.longestText)") }
        if s.id != 0 { try run("UPDATE snippets SET trigger=?, text=? WHERE id=?", [t, s.text, s.id]) }
        else { try run("INSERT INTO snippets(trigger,text) VALUES(?,?) ON CONFLICT(trigger) DO UPDATE SET text=excluded.text", [t, s.text]) }
    }
    public func deleteSnippet(_ id: Int64) throws { try run("DELETE FROM snippets WHERE id=?", [id]) }

    // MARK: Notes
    public func notes(matching q: String = "") throws -> [Note] {
        let all = try rows("SELECT id,body,made,edited,pinned FROM notes ORDER BY pinned DESC, edited DESC", []) {
            Note(id: Self.str($0, 0), body: Self.str($0, 1), made: Date(timeIntervalSince1970: sqlite3_column_double($0, 2)), edited: Date(timeIntervalSince1970: sqlite3_column_double($0, 3)), pinned: sqlite3_column_int64($0, 4) != 0) }
        return q.isEmpty ? all : all.filter { $0.body.localizedStandardContains(q) }
    }
    public func save(_ n: Note) throws {
        try run("INSERT INTO notes(id,body,made,edited,pinned) VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body, edited=excluded.edited, pinned=excluded.pinned",
                [n.id, n.body, n.made.timeIntervalSince1970, n.edited.timeIntervalSince1970, n.pinned ? 1 : 0])
    }
    public func deleteNote(_ id: String) throws { try run("DELETE FROM notes WHERE id=?", [id]) }

    // MARK: Transforms
    public func transforms() throws -> [Transform] { try rows("SELECT id,name,prompt,slot FROM transforms ORDER BY CASE slot WHEN 0 THEN 10 ELSE slot END", []) { Transform(id: Self.str($0, 0), name: Self.str($0, 1), prompt: Self.str($0, 2), slot: Int(sqlite3_column_int64($0, 3))) } }
    public func save(_ t: Transform) throws { try run("INSERT INTO transforms(id,name,prompt,slot) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, prompt=excluded.prompt, slot=excluded.slot", [t.id, t.name, t.prompt, t.slot]) }
    public func deleteTransform(_ id: String) throws { try run("DELETE FROM transforms WHERE id=?", [id]) }

    // MARK: Undo an AI rewrite
    public func swapRewrite(_ e: Entry) throws { if let b = e.before { try run("UPDATE history SET text=?, before=? WHERE id=?", [b, e.text, e.id]) } }
    public func setSound(_ id: Int64, _ name: String?) throws { try run("UPDATE history SET sound=NULLIF(?,'') WHERE id=?", [name ?? "", id]) }

    // MARK: Figures
    static let dayFormat: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    public static func day(_ d: Date) -> String { dayFormat.string(from: d) }
    /// How many words were taken out or changed on the way from heard to pasted.
    public static func fixes(raw: String, text: String) -> Int {
        let a = Learn.tokens(raw), b = Learn.tokens(text); guard a.count < 5000, b.count < 5000 else { return 0 }
        let d = b.difference(from: a); return max(d.removals.count, d.insertions.count)
    }
    public func count(words: Int, seconds: Double, app: String, fixes: Int, at: Date = Date()) throws {
        try run("INSERT INTO usage(day,app,words,seconds,count,fixes) VALUES(?,?,?,?,1,?) ON CONFLICT(day,app) DO UPDATE SET words=words+excluded.words, seconds=seconds+excluded.seconds, count=count+1, fixes=fixes+excluded.fixes", [Self.day(at), app, words, seconds, fixes])
    }
    public func insights(now: Date = Date()) throws -> Insights {
        var s = Insights(), byApp: [String: Int] = [:]
        for r in try rows("SELECT day,app,words,seconds,count,fixes FROM usage", [], { (Self.str($0, 0), Self.str($0, 1), Int(sqlite3_column_int64($0, 2)), sqlite3_column_double($0, 3), Int(sqlite3_column_int64($0, 4)), Int(sqlite3_column_int64($0, 5))) }) {
            s.days[r.0, default: 0] += r.2; byApp[r.1.isEmpty ? "Other" : r.1, default: 0] += r.2; s.words += r.2; s.seconds += r.3; s.dictations += r.4; s.fixes += r.5
        }
        s.apps = byApp.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
        let cal = Calendar(identifier: .gregorian)
        func back(_ n: Int) -> String { Self.day(cal.date(byAdding: .day, value: -n, to: now)!) }
        // Today still counts as unbroken until it is over.
        var n = s.days[back(0)] == nil ? 1 : 0; while s.days[back(n)] != nil { s.streak += 1; n += 1 }
        var run = 0, last: Date?
        for d in s.days.keys.sorted().compactMap({ Self.dayFormat.date(from: $0) }) {
            run = last.map { cal.dateComponents([.day], from: $0, to: d).day == 1 } == true ? run + 1 : 1
            s.longestStreak = max(s.longestStreak, run); last = d
        }
        return s
    }
    public func resetFigures() throws { try run("DELETE FROM usage") }

    // MARK: Moving between devices
    public func export() throws -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(HarkFile(version: 1, words: terms().map { .init(write: $0.write, heard: $0.heard) }, snippets: snippets(), transforms: transforms(), notes: notes()))
    }
    /// Adds what is new and keeps the newer copy of a note. Never removes anything.
    @discardableResult public func bring(in data: Data) throws -> (words: Int, snippets: Int, notes: Int) {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let f = try? d.decode(HarkFile.self, from: data), f.version == 1 else { throw Failure(message: "This is not a Hark file, or it is from a newer version") }
        let before = (try terms().count, try snippets().count)
        for w in f.words { try teach(w.write, heard: w.heard) }
        for s in f.snippets { try save(Snippet(trigger: s.trigger, text: s.text)) }
        let mine = Dictionary(uniqueKeysWithValues: try transforms().map { ($0.id, $0) })
        var used = Set(mine.values.map(\.slot))
        for var t in f.transforms where mine[t.id] == nil {
            if used.contains(t.slot) { guard let s = (1...9).first(where: { !used.contains($0) }) else { continue }; t.slot = s }
            used.insert(t.slot); try save(t)
        }
        let old = Dictionary(uniqueKeysWithValues: try notes().map { ($0.id, $0) }); var n = 0
        for x in f.notes where old[x.id].map({ $0.edited < x.edited }) ?? true { try save(x); n += 1 }
        return (try terms().count - before.0, try snippets().count - before.1, n)
    }
}
