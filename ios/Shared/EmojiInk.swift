import CoreText
import UIKit

/// Draws emoji as pictures without filling the keyboard's memory.
/// iOS keeps every emoji it has ever drawn, about 90 MB for the whole list, and closes a keyboard long before that.
/// Those pictures belong to the font, so this opens its own copy of the font and swaps it for a new one every so often.
final class EmojiInk {
    private let size: CGFloat, scale: CGFloat
    private let system: CTFont, file: URL?
    private var font: CTFont, drawn = 0
    private static let most = 80
    /// False when the font file cannot be opened, and the ordinary font is used instead.
    private(set) var ownFont = false

    init(size: CGFloat, scale: CGFloat) {
        self.size = size; self.scale = max(1, scale)
        system = CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil)
        file = CTFontCopyAttribute(system, kCTFontURLAttribute) as? URL
        font = system; renew()
    }
    private func renew() {
        drawn = 0
        guard let file, let p = CGDataProvider(url: file as CFURL), let g = CGFont(p), g.numberOfGlyphs > 1000 else { font = system; ownFont = false; return }
        font = CTFontCreateWithGraphicsFont(g, size, nil, nil); ownFont = true
    }
    private func line(_ e: String, _ f: CTFont) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: e, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f])) }

    /// The emoji in the middle of a square.
    func picture(_ e: String, side: CGFloat) -> UIImage? {
        if drawn >= Self.most { renew() }; drawn += 1
        let px = Int((side * scale).rounded(.up))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        let l = line(e, font); var up: CGFloat = 0, down: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(l, &up, &down, nil))
        c.textPosition = CGPoint(x: (side - w) / 2, y: (side - up - down) / 2 + down)
        CTLineDraw(l, c)
        return c.makeImage().map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
    }

    #if DEBUG
    static func megabytes() -> Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Double(i.phys_footprint) / 1048576
    }
    /// Draws the whole list and says what it cost. Launch the app with -check-emoji.
    static func check() {
        guard let u = Bundle.main.builtInPlugInsURL?.appendingPathComponent("HarkKeyboard.appex/Emoji.txt"), let t = try? String(contentsOf: u, encoding: .utf8) else { print("EMOJI no list"); return }
        let all = t.split(separator: "\n").filter { $0.contains("\t") }.flatMap { $0.split(separator: "\t")[1].split(separator: " ").map { String($0.drop { $0 == "+" }.split(separator: ",")[0]) } }
        let ink = EmojiInk(size: 31, scale: 3), a = megabytes(), t0 = Date(); var most = a, blank = 0
        for e in all { autoreleasepool { if ink.picture(e, side: 40) == nil { blank += 1 }; most = max(most, megabytes()) } }
        print("EMOJI \(all.count) drawn, own font \(ink.ownFont), \(blank) failed, start \(Int(a)) MB, peak \(Int(most)) MB, end \(Int(megabytes())) MB, \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        let c = UITextChecker(), f = Fixer(isWord: { c.knows($0) }, guesses: { c.ideas($0) }), slips = ["thikn", "tommrow", "availsble", "meetign", "becuase", "recieve", "questiom", "weekwnd", "definately", "buisness"]
        _ = f.look(before: "see teh", after: nil); let t1 = Date(); var slow = 0.0
        let out = slips.map { s -> String in let t = Date(); let b = f.look(before: "see " + s, after: nil)?.best ?? "-"; slow = max(slow, Date().timeIntervalSince(t)); return b }
        print("FIX \(UITextChecker.british) \(out) average \(Int(Date().timeIntervalSince(t1) * 100)) ms, slowest \(Int(slow * 1000)) ms")
    }
    #endif
}
