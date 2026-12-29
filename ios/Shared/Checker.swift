import UIKit

/// The iPhone's own spelling checker, asked about British English.
extension UITextChecker {
    static let british: String = { let all = availableLanguages; return all.first { $0 == "en_GB" } ?? all.first { $0.hasPrefix("en") } ?? "en_GB" }()
    func knows(_ w: String) -> Bool {
        rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length), startingAt: 0, wrap: false, language: Self.british).location == NSNotFound
    }
    func ideas(_ w: String) -> [String] { guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: Self.british) ?? [] }
}
