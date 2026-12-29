import Foundation
import SQLite3

/// Notes from a call or meeting: who said what, then an optional summary.
public struct Meeting: Identifiable, Equatable, Hashable, Sendable {
    public struct Line: Codable, Equatable, Hashable, Sendable {
        /// True for the owner's microphone, false for everyone else, heard through the computer's sound.
        public var me: Bool, at: Double, text: String
        public init(me: Bool, at: Double, text: String) { self.me = me; self.at = at; self.text = text }
    }
    public var id: String, title: String, began: Date, seconds: Double, lines: [Line], summary: String
    public init(id: String = UUID().uuidString, title: String, began: Date = Date(), seconds: Double = 0, lines: [Line] = [], summary: String = "") {
        self.id = id; self.title = title; self.began = began; self.seconds = seconds; self.lines = lines; self.summary = summary
    }
    public var transcript: String { lines.map { "\($0.me ? "Me" : "Others"): \($0.text)" }.joined(separator: "\n") }

    /// Without headphones the microphone also hears the other people. True when a line of mine is really theirs.
    public static func isEcho(_ mine: String, of theirs: [String]) -> Bool {
        let a = Learn.tokens(mine).map { $0.lowercased() }; guard a.count >= 4 else { return false }
        var pool: [String: Int] = [:]; for t in theirs { for w in Learn.tokens(t) { pool[w.lowercased(), default: 0] += 1 } }
        var same = 0; for w in a where pool[w, default: 0] > 0 { pool[w]! -= 1; same += 1 }
        return Double(same) / Double(a.count) >= 0.75
    }
}

/// Decides where to end one line and begin the next: at a pause, or after a while if nobody pauses.
public struct LineCutter: Sendable {
    public enum Move: Equatable, Sendable { case wait, begin, go, cut }
    public var quietBelow: Float, pause: Double, longest: Double
    private var talking = false, quiet = 0.0, length = 0.0
    public init(quietBelow: Float = 0.004, pause: Double = 0.9, longest: Double = 40) { self.quietBelow = quietBelow; self.pause = pause; self.longest = longest }
    /// `loud` is the level of the next piece of sound and `seconds` how long it is.
    public mutating func hear(_ loud: Float, _ seconds: Double) -> Move {
        if !talking { guard loud >= quietBelow else { return .wait }; talking = true; quiet = 0; length = seconds; return .begin }
        length += seconds; quiet = loud < quietBelow ? quiet + seconds : 0
        if quiet >= pause || (length >= longest && quiet >= 0.15) || length >= longest * 1.5 { talking = false; return .cut }
        return .go
    }
}

extension Store {
    func makeMeetings() throws { try run("CREATE TABLE IF NOT EXISTS meetings(id TEXT PRIMARY KEY, title TEXT NOT NULL, began REAL NOT NULL, seconds REAL NOT NULL, lines TEXT NOT NULL, summary TEXT NOT NULL)") }
    public func meetings() throws -> [Meeting] {
        try rows("SELECT id,title,began,seconds,lines,summary FROM meetings ORDER BY began DESC", []) {
            Meeting(id: Self.str($0, 0), title: Self.str($0, 1), began: Date(timeIntervalSince1970: sqlite3_column_double($0, 2)), seconds: sqlite3_column_double($0, 3),
                    lines: (try? JSONDecoder().decode([Meeting.Line].self, from: Data(Self.str($0, 4).utf8))) ?? [], summary: Self.str($0, 5)) }
    }
    public func save(_ m: Meeting) throws {
        let l = String(decoding: try JSONEncoder().encode(m.lines), as: UTF8.self)
        try run("INSERT INTO meetings(id,title,began,seconds,lines,summary) VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title, seconds=excluded.seconds, lines=excluded.lines, summary=excluded.summary",
                [m.id, m.title, m.began.timeIntervalSince1970, m.seconds, l, m.summary])
    }
    public func deleteMeeting(_ id: String) throws { try run("DELETE FROM meetings WHERE id=?", [id]) }
}
