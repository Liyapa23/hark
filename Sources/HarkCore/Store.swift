import Foundation
import SQLite3

public struct Entry: Identifiable, Equatable {
    public var id: Int64; public var at: Date; public var raw: String; public var text: String
    public var app: String; public var seconds: Double; public var waitMs: Int; public var words: Int
    /// The text before an AI rewrite, if there was one. The name of the saved sound file, if sound is kept.
    public var before: String?; public var sound: String?
}
public struct Stats: Equatable { public var words = 0, wordsThisWeek = 0, count = 0, typicalWaitMs = 0; public var spokenSeconds = 0.0; public init() {} }

/// History and dictionary, in one local file that only this user can read.
public final class Store {
    var db: OpaquePointer?
    let lock = NSRecursiveLock()
    private static let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public struct Failure: Error, LocalizedError { public let message: String; public var errorDescription: String? { message } }

    public init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.appendingPathComponent("hark.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Failure(message: "Could not open the history file") }
        chmod(path, 0o600)
        sqlite3_busy_timeout(db, 2000)
        try run("PRAGMA journal_mode=WAL"); try run("PRAGMA secure_delete=ON")
        try run("CREATE TABLE IF NOT EXISTS history(id INTEGER PRIMARY KEY, at REAL NOT NULL, raw TEXT NOT NULL, text TEXT NOT NULL, app TEXT NOT NULL, seconds REAL NOT NULL, wait_ms INTEGER NOT NULL, words INTEGER NOT NULL)")
        try run("CREATE INDEX IF NOT EXISTS history_at ON history(at)")
        for (c, t) in [("before", "TEXT"), ("sound", "TEXT")] where try !has(column: c, in: "history") { try run("ALTER TABLE history ADD COLUMN \(c) \(t)") }
        try makeMore()
        try run("CREATE TABLE IF NOT EXISTS terms(id INTEGER PRIMARY KEY, write TEXT NOT NULL UNIQUE, heard TEXT NOT NULL DEFAULT '[]')")
    }
    deinit { sqlite3_close(db) }

    // MARK: History
    @discardableResult
    public func add(raw: String, text: String, app: String, seconds: Double, waitMs: Int, at: Date = Date(), before: String? = nil, sound: String? = nil) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO history(at,raw,text,app,seconds,wait_ms,words,before,sound) VALUES(?,?,?,?,?,?,?,NULLIF(?,''),NULLIF(?,''))",
                [at.timeIntervalSince1970, raw, text, app, seconds, waitMs, text.split(whereSeparator: \.isWhitespace).count, before ?? "", sound ?? ""])
        return sqlite3_last_insert_rowid(db)
    }
    public func history(matching q: String = "", limit: Int = 200) throws -> [Entry] {
        let like = "%" + q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
        return try rows("SELECT id,at,raw,text,app,seconds,wait_ms,words,before,sound FROM history WHERE text LIKE ? ESCAPE '\\' OR app LIKE ? ESCAPE '\\' ORDER BY at DESC, id DESC LIMIT ?", [like, like, limit]) {
            Entry(id: sqlite3_column_int64($0, 0), at: Date(timeIntervalSince1970: sqlite3_column_double($0, 1)), raw: Self.str($0, 2), text: Self.str($0, 3),
                  app: Self.str($0, 4), seconds: sqlite3_column_double($0, 5), waitMs: Int(sqlite3_column_int64($0, 6)), words: Int(sqlite3_column_int64($0, 7)),
                  before: Self.opt($0, 8), sound: Self.opt($0, 9))
        }
    }
    public func updateText(_ id: Int64, _ text: String) throws { try run("UPDATE history SET text=?, words=? WHERE id=?", [text, text.split(whereSeparator: \.isWhitespace).count, id]) }
    public func updateWait(_ id: Int64, _ ms: Int) throws { try run("UPDATE history SET wait_ms=? WHERE id=?", [ms, id]) }
    public func delete(_ id: Int64) throws { try run("DELETE FROM history WHERE id=?", [id]) }
    public func deleteHistory(before: Date? = nil) throws {
        if let before { try run("DELETE FROM history WHERE at<?", [before.timeIntervalSince1970]) } else { try run("DELETE FROM history") }
        try run("PRAGMA wal_checkpoint(TRUNCATE)")
    }
    public func stats(now: Date = Date()) throws -> Stats {
        var s = Stats()
        _ = try rows("SELECT COALESCE(SUM(words),0), COUNT(*), COALESCE(SUM(seconds),0), COALESCE(SUM(CASE WHEN at>=? THEN words ELSE 0 END),0) FROM history", [now.timeIntervalSince1970 - 7 * 86400]) {
            s.words = Int(sqlite3_column_int64($0, 0)); s.count = Int(sqlite3_column_int64($0, 1)); s.spokenSeconds = sqlite3_column_double($0, 2); s.wordsThisWeek = Int(sqlite3_column_int64($0, 3))
        }
        let waits = try rows("SELECT wait_ms FROM (SELECT wait_ms, at FROM history WHERE wait_ms>0 ORDER BY at DESC LIMIT 200) ORDER BY wait_ms", []) { Int(sqlite3_column_int64($0, 0)) }
        if !waits.isEmpty { s.typicalWaitMs = waits[waits.count / 2] }
        return s
    }

    // MARK: Dictionary
    public func terms() throws -> [Term] {
        try rows("SELECT id,write,heard FROM terms ORDER BY write COLLATE NOCASE", []) {
            Term(id: sqlite3_column_int64($0, 0), write: Self.str($0, 1), heard: (try? JSONDecoder().decode([String].self, from: Data(Self.str($0, 2).utf8))) ?? [])
        }
    }
    /// Adds a term, or adds new "heard as" phrases to one that is already there.
    public func teach(_ write: String, heard: [String] = []) throws {
        lock.lock(); defer { lock.unlock() }
        let w = write.trimmingCharacters(in: .whitespacesAndNewlines); guard !w.isEmpty else { return }
        var all = try terms().first { $0.write == w }?.heard ?? []
        for h in heard.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !h.isEmpty && !all.contains(where: { $0.caseInsensitiveCompare(h) == .orderedSame }) { all.append(h) }
        try run("INSERT INTO terms(write,heard) VALUES(?,?) ON CONFLICT(write) DO UPDATE SET heard=excluded.heard", [w, json(all)])
    }
    public func save(_ t: Term) throws { try run("UPDATE terms SET write=?, heard=? WHERE id=?", [t.write, json(t.heard), t.id]) }
    public func deleteTerm(_ id: Int64) throws { try run("DELETE FROM terms WHERE id=?", [id]) }

    /// Copies the word list out of Wispr Flow's own file. Reads nothing else in it and changes nothing.
    @discardableResult
    public func importFlowDictionary(from file: URL) throws -> Int {
        var other: OpaquePointer?
        var uri = URLComponents(); uri.scheme = "file"; uri.path = file.path; uri.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        guard FileManager.default.fileExists(atPath: file.path), sqlite3_open_v2(uri.string!, &other, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(other); throw Failure(message: "Wispr Flow's word list was not found on this Mac") }
        defer { sqlite3_close(other) }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(other, "SELECT phrase, COALESCE(replacement,'') FROM Dictionary WHERE isDeleted=0", -1, &st, nil) == SQLITE_OK else { throw Failure(message: "Wispr Flow's word list could not be read") }
        defer { sqlite3_finalize(st) }
        var n = 0
        while sqlite3_step(st) == SQLITE_ROW {
            let phrase = Self.str(st, 0), rep = Self.str(st, 1)
            if rep.isEmpty || rep == phrase { try teach(phrase) } else { try teach(rep, heard: [phrase]) }
            n += 1
        }
        return n
    }

    // MARK: Plumbing
    private func json(_ a: [String]) -> String { String(decoding: (try? JSONEncoder().encode(a)) ?? Data("[]".utf8), as: UTF8.self) }
    static func opt(_ s: OpaquePointer?, _ i: Int32) -> String? { sqlite3_column_type(s, i) == SQLITE_NULL ? nil : str(s, i) }
    func has(column: String, in table: String) throws -> Bool { try rows("PRAGMA table_info(\(table))", []) { Self.str($0, 1) }.contains(column) }
    static func str(_ s: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
    func run(_ sql: String, _ args: [Any] = []) throws { _ = try rows(sql, args) { _ in () } }
    func rows<T>(_ sql: String, _ args: [Any], _ map: (OpaquePointer?) -> T) throws -> [T] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, n, v, -1, Self.copy)
            case let v as Double: sqlite3_bind_double(st, n, v)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            default: throw Failure(message: "Unsupported value") }
        }
        var out: [T] = []
        while true {
            switch sqlite3_step(st) {
            case SQLITE_ROW: out.append(map(st))
            case SQLITE_DONE: return out
            default: throw Failure(message: String(cString: sqlite3_errmsg(db))) }
        }
    }
}
