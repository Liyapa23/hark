import Foundation

/// One word or phrase the owner has taught the app.
/// `heard` lists what the speech model tends to write; empty means "just get the spelling and capitals right".
public struct Term: Equatable, Identifiable, Hashable, Sendable {
    public var id: Int64
    public var write: String
    public var heard: [String]
    public init(id: Int64 = 0, write: String, heard: [String] = []) { self.id = id; self.write = write; self.heard = heard }
}

public struct CleanOptions: Equatable {
    public var removeFillers = true
    public var spokenCommands = true
    public var style = Style.formal
    public init(removeFillers: Bool = true, spokenCommands: Bool = true, style: Style = .formal) {
        self.removeFillers = removeFillers; self.spokenCommands = spokenCommands; self.style = style
    }
}

/// Turns what the speech model wrote into what gets pasted.
public struct Cleaner {
    public var terms: [Term]
    public var snippets: [Snippet]
    public var options: CleanOptions
    /// True when a word is ordinary English. Near-miss matching leaves ordinary words alone.
    public var isOrdinaryWord: (String) -> Bool

    public init(terms: [Term] = [], snippets: [Snippet] = [], options: CleanOptions = .init(), isOrdinaryWord: @escaping (String) -> Bool = { _ in false }) {
        self.terms = terms; self.snippets = snippets; self.options = options; self.isOrdinaryWord = isOrdinaryWord
    }

    public func clean(_ raw: String) -> String { complete(prepare(raw)) }

    /// First half: ums, spoken commands, money. An AI rewrite, if there is one, goes between the halves,
    /// so it can never change a name or a snippet.
    public func prepare(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if options.removeFillers { s = Self.dropStutters(Self.dropFillers(s)) }
        if options.spokenCommands { s = Self.applyCommands(s) }
        // "12,500 pounds" and "3 million pounds" become "£12,500" and "£3 million".
        s = s.sub("(?<![\\p{L}\\p{N}£$€.,])(\\d[\\d,]*(?:\\.\\d+)?)((?:\\s(?:thousand|million|billion|trillion))?)\\s(?:pounds|quid)\\b(?!\\s+of\\b)", "£$1$2", ci: true)
        return Self.tidySpacing(s)
    }

    /// Second half: style, then names and snippets.
    public func complete(_ prepared: String) -> String {
        guard !prepared.isEmpty else { return "" }
        // A snippet said on its own goes in exactly as written, with no full stop added.
        let alone = Self.letters(prepared)
        if let s = snippets.first(where: { Self.letters($0.trigger) == alone && !alone.isEmpty }) { return s.text }
        return Self.tidySpacing(applyTerms(options.style.apply(to: prepared, ordinary: isOrdinaryWord)))
    }

    // MARK: Ums and stutters

    static let filler = "(?:u+m+|u+h+m*|e+r+m+|er|hm+|mm+)"

    static func dropFillers(_ s: String) -> String {
        // A sentence that is only a filler ("Um. Let's go"), or one in passing with the commas around it.
        guard let re = try? NSRegularExpression(pattern: "(?:(?<=^|[.!?]\\s)\\b(\(filler))[.!?…]+|,?\\s*\\b(\(filler))\\b(?:,|…|\\.\\.\\.)?)", options: [.caseInsensitive]) else { return s }
        let ns = s as NSString
        let out = NSMutableString(string: s)
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            let word = ns.substring(with: r)
            // In capitals ("ER") it is a name or abbreviation, not a filler.
            if word == word.uppercased() { continue }
            // "Um, we should" becomes "We should".
            if word.first!.isUppercase {
                var i = m.range.location + m.range.length
                while i < out.length, let c = out.substring(with: NSRange(location: i, length: 1)).first, c.isWhitespace { i += 1 }
                if i < out.length { let r = NSRange(location: i, length: 1); out.replaceCharacters(in: r, with: out.substring(with: r).uppercased()) }
            }
            out.replaceCharacters(in: m.range, with: "")
        }
        return (out as String).sub("^[\\s,]+", "")
    }

    /// Only little words: "very very" and "had had" can be meant.
    static let starters = joinable.union(["send", "put", "can", "could", "should", "would", "will", "let", "make", "get", "go", "do", "he", "she", "they", "there", "what", "where", "how", "please", "just", "maybe", "check", "ask", "tell"])
    static let stutterWords = "the|a|an|i|to|and|of|in|is|it|we|you|for|on|with|so|but|my|our|this|i'm|it's|we're"
    static func dropStutters(_ s: String) -> String {
        let out = s.sub("\\b(\(stutterWords))(?:,?\\s+\\1\\b)+", "$1", ci: true)
            // "Can you? Can you check" is one start said twice.
            .sub("\\b(\\p{L}+ \\p{L}+(?: \\p{L}+)?)[?,] +(\\1 \\p{L})", "$2", ci: true)
        // A pause after a joining word makes the model end the sentence: "the list and? Send it" is one sentence.
        guard let re = try? NSRegularExpression(pattern: "\\b(?:and|but|the|an|my|your|our)([.?!])\\s+(\\p{Lu})(?=\\p{Ll})") else { return out }
        let ns = out as NSString, r = NSMutableString(string: out)
        for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = (ns.substring(from: m.range(at: 2).location)).prefix(while: { $0.isLetter }).lowercased()
            if starters.contains(word) { r.replaceCharacters(in: m.range(at: 2), with: ns.substring(with: m.range(at: 2)).lowercased()) }
            r.replaceCharacters(in: m.range(at: 1), with: "")
        }
        return r as String
    }

    // MARK: Spoken commands

    static let notCommandBefore = "(?<!\\b(?:a|the|this|that|another|our|your|their|his|her|my|each|every|first|whole|brand|its|one)\\s)"
    static func applyCommands(_ s: String) -> String {
        var out = s
        // Only as its own remark: "Send it Monday. Scratch that. Send it Tuesday."
        let whole = out
        out = out.sub("(?:^|(?<=[.!?\\n]))[^.!?\\n]*[.!?,]\\s*scratch that\\s*(?:[.,!]\\s*|$)", " ", ci: true)
            .trimmingCharacters(in: CharacterSet(charactersIn: " "))
        if out != whole { out = out.upper("([.!?] +)(\\p{Ll})") }
        out = out.sub("[,]?\\s*\(notCommandBefore)\\bnew paragraph\\b(?!\\s+(?:of|for|about|on|in))[.,]?\\s*", "\n\n", ci: true)
        out = out.sub("[,]?\\s*\(notCommandBefore)\\bnew line\\b(?!\\s+(?:of|for|about|on|in|item|items))[.,]?\\s*", "\n", ci: true)
        return capitaliseLines(out)
    }

    // MARK: Names and phrases

    func applyTerms(_ s: String) -> String {
        guard !terms.isEmpty || !snippets.isEmpty else { return s }
        // Every phrase to look for, longest first so "Long Way Round" wins over "Long".
        var rules: [(find: String, write: String)] = []
        for t in terms {
            for h in t.heard + [t.write] where !h.trimmingCharacters(in: .whitespaces).isEmpty {
                rules.append((h, t.write))
            }
        }
        for x in snippets where !x.trigger.trimmingCharacters(in: .whitespaces).isEmpty { rules.append((x.trigger, x.text)) }
        rules.sort { $0.find.count > $1.find.count }

        // Work on pieces so text already replaced is never matched again.
        var pieces: [(text: String, done: Bool)] = [(s, false)]
        for r in rules {
            guard let re = Self.phrase(r.find) else { continue }
            var next: [(String, Bool)] = []
            for p in pieces {
                if p.done { next.append(p); continue }
                let ns = p.text as NSString
                var at = 0
                for m in re.matches(in: p.text, range: NSRange(location: 0, length: ns.length)) {
                    if m.range.location > at { next.append((ns.substring(with: NSRange(location: at, length: m.range.location - at)), false)) }
                    next.append((r.write, true))
                    at = m.range.location + m.range.length
                }
                if at < ns.length { next.append((ns.substring(from: at), false)) }
            }
            pieces = next
        }
        return pieces.map { $0.done ? $0.text : nearMisses($0.text) }.joined()
    }

    /// "hub spot", "hub-spot" and "HubSpot" all match the phrase "hub spot".
    static func phrase(_ p: String) -> NSRegularExpression? {
        let words = p.sub("(\\p{Ll})(\\p{Lu})", "$1 $2").split(whereSeparator: { $0 == " " || $0 == "-" }).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + words.joined(separator: "[\\s-]*") + "(?![\\p{L}\\p{N}])", options: [.caseInsensitive])
    }

    /// Catches a name the model nearly got: "Brightwel" for "Brightwell". One or two words, six letters or more,
    /// same first letter, and never when every word heard is ordinary English.
    func nearMisses(_ s: String) -> String {
        let names = terms.filter { !$0.write.contains("\n") && $0.write.count <= 40 }
            .map { (write: $0.write, key: Self.letters($0.write)) }.filter { $0.key.count >= 6 }
        guard !names.isEmpty, let re = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}']+") else { return s }
        let ns = s as NSString
        let words = re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map(\.range)
        var out = "", at = 0, i = 0
        while i < words.count {
            var hit: (NSRange, String, Int)?
            for n in [2, 1] where i + n <= words.count && hit == nil {
                let last = words[i + n - 1]
                let r = NSRange(location: words[i].location, length: last.location + last.length - words[i].location)
                let text = ns.substring(with: r)
                if n == 2, text.contains(where: { ",.!?;:\n".contains($0) }) { continue }
                let key = Self.letters(text)
                let parts = words[i..<(i + n)].map { ns.substring(with: $0) }
                if parts.allSatisfy(isOrdinaryWord) { continue }
                for name in names where key.first == name.key.first && key != name.key {
                    let allowed = name.key.count >= 8 ? 2 : 1
                    if abs(key.count - name.key.count) <= allowed, Self.distance(key, name.key) <= allowed { hit = (r, name.write, n); break }
                }
            }
            if let h = hit {
                out += ns.substring(with: NSRange(location: at, length: h.0.location - at)) + h.1
                at = h.0.location + h.0.length; i += h.2
            } else { i += 1 }
        }
        return out + ns.substring(from: at)
    }

    static func letters(_ s: String) -> [Character] {
        Array(s.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber })
    }
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]; row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }

    // MARK: Fitting into the text already there

    static let joinable: Set<String> = ["the", "a", "an", "and", "but", "so", "or", "because", "then", "to", "of", "in", "on", "with", "for",
                                        "we", "you", "it", "is", "are", "that", "this", "which", "if", "when", "as", "at", "by", "from", "also", "not"]

    /// Adds a space, and drops the capital, when the cursor sits right after existing text.
    public static func fit(_ text: String, after before: String?) -> String {
        guard let before, let last = before.last, let first = text.first, !first.isNewline else { return text }
        var out = text
        let solid = before.last(where: { !$0.isWhitespace })
        if let solid, !".!?:\n\"”".contains(solid), !before.hasSuffix("\n") {
            let w = String(out.prefix(while: { $0.isLetter }))
            if joinable.contains(w.lowercased()) { out = w.lowercased() + out.dropFirst(w.count) }
        }
        if !last.isWhitespace, !"([{“\"'‘/@#-".contains(last), first.isLetter || first.isNumber || "\"“(".contains(first) { out = " " + out }
        return out
    }

    // MARK: Small helpers

    static func tidySpacing(_ s: String) -> String {
        s.sub("[ \\t]{2,}", " ").sub(" +([,.!?;:])", "$1").sub(" *\\n *", "\n").sub("\\n{3,}", "\n\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }
    static func capitaliseLines(_ s: String) -> String { s.contains("\n") ? s.upper("(^|\\n)(\\p{Ll})") : s.upper("(^)(\\p{Ll})") }
}

extension String {
    func sub(_ pattern: String, _ with: String, ci: Bool = false) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ci ? [.caseInsensitive] : []) else { return self }
        return re.stringByReplacingMatches(in: self, range: NSRange(location: 0, length: (self as NSString).length), withTemplate: with)
    }
    func upper(_ pattern: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return self }
        let ns = self as NSString; let out = NSMutableString(string: self)
        for m in re.matches(in: self, range: NSRange(location: 0, length: ns.length)) {
            out.replaceCharacters(in: m.range(at: 2), with: ns.substring(with: m.range(at: 2)).uppercased())
        }
        return out as String
    }
}
