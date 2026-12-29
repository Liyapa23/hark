import Foundation

/// Autocorrect. Looks at the word just before the cursor and decides whether it was a slip.
/// What counts as a word comes from outside, so all of this can be tested without a keyboard.
struct Fixer {
    /// `best` goes in by itself at the next space. Without one, the others are only offered.
    struct Fix: Equatable { var typed: String; var best: String?; var others: [String] = [] }
    /// What was changed, kept for one key press so that delete can put it back.
    struct Done: Equatable { var typed: String, put: String, sep: String }

    var isWord: (String) -> Bool
    var guesses: (String) -> [String]
    /// Names and words from the owner's dictionary and contacts, written the way they should look.
    var own: [String] = [] { didSet { index() } }
    /// Text replacements from Settings, by what is typed.
    var short: [String: String] = [:]
    /// Words that were put back. They are left alone from then on.
    var kept: Set<String> = []
    private var ownBy: [String: String] = [:]

    init(isWord: @escaping (String) -> Bool, guesses: @escaping (String) -> [String]) { self.isWord = isWord; self.guesses = guesses }
    private mutating func index() { ownBy = Dictionary(own.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a }) }

    /// These finish a word, so a slip is put right when one is typed.
    static func ends(_ key: String) -> Bool { key.count == 1 && " \n.,?!;:)\"…".contains(key) }

    /// The word the cursor is at the end of, and whether it starts a sentence. Nil inside links, handles, numbers and the like.
    static func word(before: String?, after: String?) -> (word: String, starts: Bool)? {
        guard let b = before, let last = b.last, last.isLetter else { return nil }
        if let n = after?.first, n.isLetter || n.isNumber || n == "'" || n == "’" { return nil }
        let w = String(b.reversed().prefix { $0.isLetter || $0 == "'" || $0 == "’" }.reversed()), rest = b.dropLast(w.count)
        guard let f = w.first, f.isLetter, w.count <= 24 else { return nil }
        if let p = rest.last, !p.isWhitespace, !"(\"“‘[".contains(p) { return nil }
        return (w, Typing.wantsCapital(before: String(rest), .sentences))
    }

    func look(before: String?, after: String?) -> Fix? {
        guard let (w, starts) = Self.word(before: before, after: after) else { return nil }
        let low = w.lowercased().replacingOccurrences(of: "’", with: "'")
        if kept.contains(low) { return nil }
        if let s = short[low] { return s == w ? nil : Fix(typed: w, best: s) }
        let caps = w.filter(\.isUppercase).count
        // PLAN, iPhone and McCoy are meant. So is a capital in the middle of a sentence, which is nearly always a name.
        if caps > 1 || (caps == 1 && (w.first?.isUppercase != true || (!starts && w.count > 1))) { return nil }
        func dress(_ s: String) -> String { caps == 1 ? s.prefix(1).uppercased() + s.dropFirst() : s }
        func fix(_ s: String) -> Fix? { let d = dress(s); return d == w ? nil : Fix(typed: w, best: d) }

        if low == "i" { return w == "i" ? Fix(typed: w, best: "I") : nil }
        if let s = Everyday.always[low] { return fix(s) }
        if low.hasPrefix("i'") { return fix("I" + low.dropFirst()) }
        if isWord(low) { return nil }
        if let o = ownBy[low] { return fix(o) }
        // Monday and Paris are only words with their capital.
        let big = low.prefix(1).uppercased() + low.dropFirst()
        if low.count > 2, isWord(big) { return fix(big) }
        guard w.count > 2 else { return nil }
        for s in Self.british(low) where isWord(s) { return fix(s) }

        var seen = Set<String>(), all: [(word: String, cost: Double)] = []
        func add(_ g: String, _ extra: Double) {
            guard g.count > 1 || g == "I" || g == "a", seen.insert(g).inserted, !g.contains("-") || low.count > 5 else { return }
            let l = g.lowercased(), c = Self.cost(low, l)
            // A capital in the middle of a guess is an abbreviation or a brand: only offered.
            let odd = g.dropFirst().contains(where: \.isUppercase) && !g.hasPrefix("I'") ? 0.8 : g.first?.isUppercase == true && !own.contains(g) ? 0.6 : g.contains("-") ? 0.6 : 0
            // "persist ant" and "potato's" are the checker clutching at straws, unless both halves are everyday words.
            let halves = l.split(separator: " ").map(String.init), poor = halves.count > 1 && !halves.allSatisfy(Everyday.words.contains) || (l.hasSuffix("'s") && !low.hasSuffix("s's"))
            all.append((g, c + extra + odd + (poor ? 0.6 : 0) - (Everyday.words.contains(l) ? 0.35 : 0)))
        }
        if low.count >= 5 { for o in own where abs(o.count - low.count) < 2 { add(o, 0) } }
        for (i, g) in guesses(low).prefix(12).enumerated() { add(g, Double(i) * 0.04) }
        // Everyday words the checker's own list can bury or miss.
        for c in Everyday.words where abs(c.count - low.count) < 2 && !seen.contains(c) && Self.cost(low, c) <= 1 { add(c, 0.1) }
        guard !all.isEmpty else { return nil }
        all.sort { $0.cost < $1.cost }
        let top = all[0], limit = low.count <= 3 ? 0.62 : low.count <= 5 ? 0.85 : low.count <= 7 ? 1.05 : 1.5
        // Two equally good answers means nobody knows, so both are offered and neither is forced.
        let clear = all.count == 1 || all[1].cost - top.cost > 0.06
        let names = all.prefix(3).filter { $0.cost < limit + 1.2 }.map { dress($0.word) }
        if top.cost <= limit, clear { return Fix(typed: w, best: names.first, others: Array(names.dropFirst().prefix(1))) }
        return names.isEmpty ? nil : Fix(typed: w, best: nil, others: Array(names.prefix(2)))
    }

    /// An American spelling, written the British way.
    static func british(_ w: String) -> [String] {
        var out: [String] = []
        for (a, b) in [("or", "our"), ("iz", "is"), ("yz", "ys"), ("eling", "elling"), ("eled", "elled")] where w.contains(a) { out.append(w.replacingOccurrences(of: a, with: b)) }
        if w.hasSuffix("ter") || w.hasSuffix("ber") { out.append(w.dropLast(2) + "re") }
        if w.hasSuffix("log") { out.append(w + "ue") }
        return out
    }

    /// How likely one word is a slip for the other: near 0 is almost certain. A key next door costs less than one across the keyboard.
    static func cost(_ typed: String, _ meant: String) -> Double {
        let a = Array(typed), b = Array(meant), n = a.count, m = b.count
        if a == b { return 0 }
        guard abs(n - m) < 4, n > 0, m > 0 else { return 9 }
        var d = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
        for i in 1...n { d[i][0] = d[i - 1][0] + 1 }
        for j in 1...m { d[0][j] = d[0][j - 1] + gap(b, j - 1) }
        for i in 1...n { for j in 1...m {
            var v = d[i - 1][j - 1] + swap(a[i - 1], b[j - 1]) + (i == 1 && j == 1 && a[0] != b[0] ? 0.25 : 0)
            // One letter too many: cheap when doubled, or when the finger caught the key beside it.
            let extra = i > 1 && a[i - 1] == a[i - 2] ? 0.45 : (i > 1 && near(a[i - 1], a[i - 2])) || (i < n && near(a[i - 1], a[i])) ? 0.65 : 0.9
            v = min(v, d[i - 1][j] + extra, d[i][j - 1] + gap(b, j - 1))
            if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1], a[i - 1] != a[i - 2] { v = min(v, d[i - 2][j - 2] + 0.55) }
            d[i][j] = v
        } }
        return d[n][m]
    }
    /// The price of a letter that was left out.
    private static func gap(_ b: [Character], _ j: Int) -> Double {
        if b[j] == "'" { return 0.15 }
        if b[j] == " " || b[j] == "-" { return 0.5 }
        if j > 0, b[j] == b[j - 1] { return 0.45 }
        return j == 0 ? 1.1 : 0.8
    }
    private static func swap(_ x: Character, _ y: Character) -> Double {
        if x == y { return 0 }
        if near(x, y) { return 0.6 }
        if x.isLetter, y.isLetter, x.folded == y.folded { return 0.1 }
        return "aeiouy".contains(x) && "aeiouy".contains(y) ? 0.7 : 1
    }
    static func near(_ x: Character, _ y: Character) -> Bool { beside[x]?.contains(y) == true }
    private static let beside: [Character: Set<Character>] = {
        let rows = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
        var at: [(Character, Double, Double)] = []
        for (r, row) in rows.enumerated() { for (i, c) in row.0.enumerated() { at.append((c, Double(i) + row.1, Double(r))) } }
        return Dictionary(uniqueKeysWithValues: at.map { a in (a.0, Set(at.filter { $0.0 != a.0 && abs($0.1 - a.1) <= 1.01 && abs($0.2 - a.2) <= 1 }.map(\.0))) })
    }()
}

private extension Character { var folded: String { String(self).folding(options: .diacriticInsensitive, locale: nil) } }

/// Everyday English. The iPhone's checker knows what is a word but not which ones people use, so these win a close call.
enum Everyday {
    /// Always put right, even where the checker would let them pass.
    static let always: [String: String] = [
        "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't", "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "arent": "aren't", "wasnt": "wasn't", "werent": "weren't",
        "hasnt": "hasn't", "havent": "haven't", "hadnt": "hadn't", "shouldnt": "shouldn't", "couldnt": "couldn't", "wouldnt": "wouldn't", "mustnt": "mustn't", "youre": "you're", "youve": "you've", "youll": "you'll", "youd": "you'd",
        "theyre": "they're", "theyve": "they've", "theyll": "they'll", "theyd": "they'd", "weve": "we've", "thats": "that's", "thatll": "that'll", "whats": "what's", "heres": "here's", "theres": "there's", "wheres": "where's", "hows": "how's",
        "whos": "who's", "itll": "it'll", "hes": "he's", "shes": "she's", "aint": "ain't", "alot": "a lot", "teh": "the", "hte": "the", "adn": "and", "nad": "and", "taht": "that", "thta": "that", "waht": "what", "yuo": "you", "jsut": "just", "ot": "to", "fo": "of", "si": "is",
        // Misspelt so often that everybody knows what was meant.
        "wierd": "weird", "neice": "niece", "peice": "piece", "tounge": "tongue", "grammer": "grammar", "collegue": "colleague", "collegues": "colleagues", "occassion": "occasion", "occassionally": "occasionally", "publically": "publicly", "independant": "independent",
        "maintainance": "maintenance", "restaraunt": "restaurant", "restaraunts": "restaurants", "probly": "probably", "prolly": "probably", "rember": "remember", "adress": "address", "schedual": "schedule", "embarass": "embarrass", "embarassing": "embarrassing", "embarassed": "embarrassed",
        "definatly": "definitely", "definetly": "definitely", "defiantely": "definitely", "exagerate": "exaggerate", "guage": "gauge", "momento": "memento", "persue": "pursue", "threshhold": "threshold", "wether": "whether", "thankyou": "thank you", "aswell": "as well", "infront": "in front", "incase": "in case", "eachother": "each other"]
    static let words: Set<String> = Set("""
    a able about above across act actually add after afternoon again against ago agree ahead air all allow almost along already alright also although always am amazing among an and another answer any anymore anyone anything anyway apart are area around arrive as ask asked at available away awesome
    baby back bad bag bank be beautiful because become bed been before behind being believe best better between big birthday bit black blue board body book both bottom box boy brain break breakfast bring brother brought build building business but buy by
    call called calling came can cannot car card care case catch cause centre certain chance change changed check child children choose city class clean clear close coffee cold come comes coming company complete completely consider contact continue control conversation cool correct cost could country couple course create cup cut
    dad daily dark data date daughter day days deal decide decision definitely design did difference different difficult dinner do does doing done door down draft drink drive during
    each early easy eat edit effort either else email end enjoy enough especially even evening event ever every everyone everything exactly example excellent excited expect experience explain extra eye
    face fact family far fast father favourite feel feeling few figure file fill film final finally find fine finish finished first five fix focus follow following food for forget form forward found four free friend friends from front full fun funny future
    game gave general get getting girl give given glad go goes going gone good got great green group grow guess guy guys
    had half hand happen happened happy hard has have having he head health hear heard heart hello help her here hey hi high him himself his hit hold holiday home hope hopefully hot hour hours house how however hundred
    idea if image immediately important in information inside instead interested interesting into invite is issue it its itself
    job join just keep kept key kid kids kind knew know known language large last late later latest laugh lead learn least leave left less let letter level life light like likely line link list listen little live local long look looking looks lose lost lot lots love lovely low lunch
    made main make makes making man many market matter may maybe me mean means meant meet meeting meetings member message messages met might mind mine minute minutes miss missed moment money month months more morning most mother move moved movie much mum music must my myself
    name near nearly necessary need needed needs never new news next nice night no nobody none normal not note nothing notice now number
    obviously of off offer office often oh ok okay old on once one only open option or order other others our out outside over own
    page paid paper parents part party pass past pay people perfect perhaps person phone photo photos pick picture piece place plan plans play please plus point possible post power prefer present pretty price probably problem process product project public pull put
    question questions quick quickly quite reach read ready real really reason receive received recent recommend red remember reply report request rest result review right road room run running
    safe said same sat save saw say saying says school second see seem seems seen send sense sent separate serious service set several shall share she shop short should show side sign similar simple since single sister sit situation six sleep slow small so social some someone something sometimes somewhere son soon sorry sort sound space speak special specific spend stand start started state stay step still stop store story street strong stuff such suggest summer support sure surprise system
    table take taken takes taking talk talked talking tea team tell ten test text than thank thanks that the their them themselves then there these they thing things think thinking this those though thought thousand three through time times to today together told tomorrow tonight too took top total touch towards town train travel tried trip true truth try trying turn two type
    under understand unfortunately until up update us use used useful using usually version very video view visit voice wait waiting walk wall want wanted wants was watch water way we wear weather website week weekend weeks welcome well went were what whatever when where whether which while white who whole why wife will window wish with within without woman women wonder wonderful word words work worked working works world worry worth would write writing written wrong
    yeah year years yes yesterday yet you young your yours yourself
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
