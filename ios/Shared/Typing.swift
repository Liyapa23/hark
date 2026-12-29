import Foundation

/// Capitals, spacing and deleting, worked out from the text before the cursor.
enum Typing {
    enum Capitals: Int { case none = 0, words, sentences, all }

    static func wantsCapital(before: String?, _ mode: Capitals) -> Bool {
        guard mode != .none else { return false }
        if mode == .all { return true }
        guard let b = before, let last = b.last else { return true }
        if last.isNewline { return true }
        guard last.isWhitespace else { return false }
        if mode == .words { return true }
        var rest = Substring(b)
        while let c = rest.last, c.isWhitespace { if c.isNewline { return true }; rest.removeLast() }
        while let c = rest.last, "\"'”’)]".contains(c) { rest.removeLast() }
        guard let end = rest.last else { return true }
        guard ".!?".contains(end) else { return false }
        // "e.g. " and "i.e. " do not end a sentence.
        let word = rest.split(whereSeparator: \.isWhitespace).last.map(String.init)?.lowercased() ?? ""
        return !["e.g.", "i.e.", "etc.", "vs.", "approx."].contains(word)
    }

    /// True when a second space should become a full stop.
    static func spaceMakesStop(before: String?, sinceLastSpace: TimeInterval?) -> Bool {
        guard let gap = sinceLastSpace, gap < 0.9, let b = before, b.hasSuffix(" "), let c = b.dropLast().last else { return false }
        return c.isLetter || c.isNumber || "\"'”’)]%".contains(c)
    }

    /// How much one step of a held delete key takes: single characters first, then whole words.
    static func deleteStep(before: String?, repeats: Int) -> Int {
        guard repeats > 14, let b = before, !b.isEmpty else { return 1 }
        let gap = b.reversed().prefix { $0.isWhitespace }.count
        let word = b.dropLast(gap).reversed().prefix { !$0.isWhitespace }.count
        return max(1, gap + word)
    }

    /// How many characters to take out to undo an insert, or nil if the text has changed since.
    /// iOS may show only the end of long text, so the part that is visible has to match.
    static func undoCount(inserted: String, before: String?) -> Int? {
        guard !inserted.isEmpty, let b = before, !b.isEmpty else { return nil }
        if b.hasSuffix(inserted) { return inserted.count }
        return b.count < inserted.count && inserted.hasSuffix(b) ? inserted.count : nil
    }

    /// Which text box the keyboard is in. Apple says there is always an answer, but while a keyboard is closing there can be none,
    /// and asking the usual way then crashes. This asks in a way that can take no for an answer.
    static func boxID(_ proxy: AnyObject) -> String? {
        let ask = NSSelectorFromString("documentIdentifier")
        guard proxy.responds(to: ask), let id = proxy.perform(ask)?.takeUnretainedValue() else { return nil }
        return (id as? UUID)?.uuidString
    }

    /// After these, the keyboard goes back to letters by itself.
    static func returnsToLetters(after key: String) -> Bool { key == " " || key == "'" }

    /// Words for the return key, in the order iOS numbers them.
    static func returnLabel(_ kind: Int) -> String {
        let all = ["return", "Go", "Search", "Join", "Next", "Route", "Search", "Send", "Search", "Done", "Emergency", "Continue"]
        return all.indices.contains(kind) ? all[kind] : all[0]
    }

    static let accents: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "ã", "å", "æ"], "c": ["ç", "ć"], "e": ["é", "è", "ê", "ë"], "i": ["í", "ì", "î", "ï"],
        "l": ["ł"], "n": ["ñ", "ń"], "o": ["ó", "ò", "ô", "ö", "õ", "ø", "œ"], "s": ["ß", "ś"], "u": ["ú", "ù", "û", "ü"],
        "y": ["ÿ", "ý"], "z": ["ž", "ź"], "£": ["€", "$", "¥"], "-": ["–", "•"], ".": ["…"], "0": ["°"]]
}
