import Foundation

/// How the finished text should sound. Chosen for each kind of app.
public enum Style: String, CaseIterable, Identifiable, Codable, Sendable {
    case formal, casual, veryCasual, excited
    public var id: String { rawValue }
    public var name: String { switch self { case .formal: "Formal"; case .casual: "Casual"; case .veryCasual: "Very casual"; case .excited: "Excited" } }
    public var about: String { switch self {
        case .formal: "Capitals and full punctuation"
        case .casual: "Capitals, no full stop at the end"
        case .veryCasual: "Small letters, light punctuation"
        case .excited: "Ends with an exclamation mark" } }
    public var example: String { apply(to: "Thanks for today. Are you free on Friday? Let's have lunch.") { _ in true } }

    /// `ordinary` says whether a word is plain English, so names keep their capital.
    public func apply(to s: String, ordinary: (String) -> Bool) -> String {
        guard !s.isEmpty else { return s }
        switch self {
        case .formal: return s
        case .casual: return Self.sentences(s) <= 10 ? Self.dropLastStop(s) : s
        case .veryCasual:
            var out = Array(Self.dropLastStop(s)), atStart = true, i = 0
            while i < out.count {
                let ch = out[i]
                if atStart, ch.isLetter {
                    let w = String(out[i...].prefix { $0.isLetter || $0 == "'" || $0 == "’" })
                    let isI = w == "I" || w.hasPrefix("I'") || w.hasPrefix("I’")
                    if !isI, w.count == 1 || w != w.uppercased(), ordinary(w) { out[i] = Character(ch.lowercased()) }
                    atStart = false; i += w.count; continue
                }
                if ".!?\n".contains(ch) { atStart = true } else if !ch.isWhitespace { atStart = false }
                i += 1
            }
            return String(out)
        case .excited:
            return s.sub("(?<![.])\\.(\\s*)$", "!$1").sub("^((?:Hi|Hello|Hey|Thanks|Thank you|Great|Brilliant|Amazing|Congratulations)[^.!?\\n]{0,40})\\.(?=\\s)", "$1!", ci: true)
        }
    }
    static func dropLastStop(_ s: String) -> String { s.sub("(?<![.])\\.(\\s*)$", "$1") }
    static func sentences(_ s: String) -> Int { max(1, s.sub("[.!?]+(?=\\s|$)", "\u{1}").filter { $0 == "\u{1}" }.count) }
}

public enum Cleanup: String, CaseIterable, Identifiable, Codable, Sendable {
    case none, light, medium
    public var id: String { rawValue }
    public var name: String { switch self { case .none: "None"; case .light: "Light"; case .medium: "Medium" } }
    public var about: String { switch self {
        case .none: "Exactly what was heard, ums and all"
        case .light: "Takes out ums, repeats and false starts"
        case .medium: "Light, then rewords for clarity. Needs Apple Intelligence" } }
}

/// The kind of app the text is going into.
public enum Place: String, CaseIterable, Identifiable, Codable, Sendable {
    case personal, work, email, other
    public var id: String { rawValue }
    public var name: String { switch self { case .personal: "Personal messages"; case .work: "Work messages"; case .email: "Email"; case .other: "Everything else" } }
    public var about: String { switch self {
        case .personal: "WhatsApp, Messages, Telegram, Signal"
        case .work: "Slack, Teams, Discord, Google Chat"
        case .email: "Mail, Outlook, Gmail, Spark"
        case .other: "Notes, documents and the rest" } }

    /// Nil for terminals, code editors and AI chats, where the words should go in untouched by a style.
    public static func of(bundle: String, title: String = "") -> Place? {
        let b = bundle.lowercased(), t = title.lowercased()
        func has(_ s: String, _ l: [String]) -> Bool { l.contains { s.contains($0) } }
        if has(b, ["terminal", "iterm", "ghostty", "warp", "vscode", "cursor", "xcode", "jetbrains", "zed", "sublime", "claude", "openai", "chatgpt", "perplexity", "gemini"]) { return nil }
        if has(b, ["com.apple.mobilesms", "whatsapp", "telegram", "ru.keepcoder", "signal", "messenger", "instagram", "snapchat"]) { return .personal }
        if has(b, ["slack", "teams", "discord", "zoom", "mattermost", "lark"]) { return .work }
        if has(b, ["com.apple.mail", "outlook", "spark", "superhuman", "airmail", "mimestream", "thunderbird"]) { return .email }
        if has(b, ["safari", "chrome", "firefox", "edge", "arc", "browser", "brave", "vivaldi", "opera"]) {
            if has(t, ["gmail", "outlook", "proton mail", "titan", "inbox"]) { return .email }
            if has(t, ["slack", "microsoft teams", "google chat", "discord"]) { return .work }
            if has(t, ["whatsapp", "messenger", "instagram", "telegram"]) { return .personal }
            if has(t, ["claude", "chatgpt", "gemini", "perplexity"]) { return nil }
        }
        return .other
    }
}

/// Said phrase in, longer text out.
public struct Snippet: Equatable, Identifiable, Hashable, Codable, Sendable {
    public static let longestTrigger = 60, longestText = 4000
    public var id: Int64; public var trigger: String; public var text: String
    public init(id: Int64 = 0, trigger: String, text: String) { self.id = id; self.trigger = trigger; self.text = text }
}
