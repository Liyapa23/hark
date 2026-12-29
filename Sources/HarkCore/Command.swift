import Foundation

public enum Command {
    /// "Search for train times" gives "train times". Nil for anything that is not plainly a web search.
    public static func search(in wish: String) -> String? {
        let re = try! NSRegularExpression(pattern: "^(?:please\\s+)?(?:(?:google|search(?:\\s+(?:the\\s+web|the\\s+internet|online|google))?\\s+for|look\\s+up)\\s+)(.+?)[.?!]*$", options: [.caseInsensitive])
        let ns = wish as NSString
        guard !wish.contains("\n"), let m = re.firstMatch(in: wish, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}
extension Learn {
    /// A correction worth offering: a name or an unusual word that sounds roughly alike, not a change of mind.
    public static func looksLikeName(_ l: Lesson, ordinary: (String) -> Bool) -> Bool {
        let words = l.write.split(separator: " ").map(String.init)
        guard !words.isEmpty, l.write.contains(where: \.isLetter), l.write.lowercased() != l.heard.lowercased() || l.write.dropFirst().contains(where: \.isUppercase) else { return false }
        if words.allSatisfy(ordinary), !words.contains(where: { $0.dropFirst().contains(where: \.isUppercase) }) { return false }
        let a = Cleaner.letters(l.heard), b = Cleaner.letters(l.write)
        return !a.isEmpty && !b.isEmpty && Cleaner.distance(a, b) * 2 <= max(a.count, b.count)
    }
}
