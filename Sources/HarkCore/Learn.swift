import Foundation

/// Works out what a correction teaches: "email be here" fixed to "email Beehiiv" gives "be here" -> "Beehiiv".
public enum Learn {
    public struct Lesson: Equatable, Hashable { public var heard: String; public var write: String
        public init(heard: String, write: String) { self.heard = heard; self.write = write } }

    public static func lessons(from old: String, to new: String) -> [Lesson] {
        let a = tokens(old), b = tokens(new)
        guard !a.isEmpty, !b.isEmpty, a.count < 2000, b.count < 2000 else { return [] }
        var t = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                t[i][j] = a[i] == b[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var out: [Lesson] = [], i = 0, j = 0, x: [String] = [], y: [String] = []
        func flush() {
            // A swap of a few words is a lesson. Added, removed or rewritten text is just editing.
            if (1...4).contains(x.count), (1...4).contains(y.count) {
                let l = Lesson(heard: x.joined(separator: " "), write: y.joined(separator: " "))
                if !out.contains(l) { out.append(l) }
            }
            x = []; y = []
        }
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] { flush(); i += 1; j += 1 }
            else if j >= b.count || (i < a.count && t[i + 1][j] >= t[i][j + 1]) { x.append(a[i]); i += 1 }
            else { y.append(b[j]); j += 1 }
        }
        flush()
        return out
    }

    static func tokens(_ s: String) -> [String] {
        s.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"“”()")) }.filter { !$0.isEmpty }
    }
}
