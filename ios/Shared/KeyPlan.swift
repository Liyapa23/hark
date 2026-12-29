import CoreGraphics
import Foundation

enum Page: Equatable { case letters, numbers, symbols }
enum Key: Hashable { case char(String), shift, delete, letters, numbers, symbols, globe, emoji, space, enter }

/// Where every key sits. `touch` areas meet edge to edge, so there is no dead gap between keys.
struct KeyPlan {
    struct Spot: Equatable { var key: Key; var cap: CGRect; var touch: CGRect }
    var spots: [Spot] = []

    static func rows(_ p: Page) -> [[String]] {
        func s(_ t: String) -> [String] { t.map(String.init) }
        switch p {
        case .letters: return [s("qwertyuiop"), s("asdfghjkl"), s("zxcvbnm")]
        case .numbers: return [s("1234567890"), s("-/:;()£&@\""), s(".,?!'")]
        case .symbols: return [s("[]{}#%^*+="), s("_\\|~<>€$¥•"), s(".,?!'")]
        }
    }

    init(page: Page, size: CGSize, globe: Bool) {
        guard size.width > 100, size.height > 60 else { return }
        let tall = size.height > 190
        let w = size.width, side: CGFloat = 3, rowH = size.height / 4, gap: CGFloat = 6, vgap: CGFloat = tall ? 11 : 7
        let unit = (w - 2 * side) / 10
        func add(_ k: Key, _ x: CGFloat, _ width: CGFloat, _ row: Int, from: CGFloat? = nil, to: CGFloat? = nil) {
            let y = CGFloat(row) * rowH, a = from ?? x, b = to ?? x + width
            spots.append(.init(key: k, cap: CGRect(x: x + gap / 2, y: y + vgap / 2, width: width - gap, height: rowH - vgap),
                               touch: CGRect(x: a, y: y, width: b - a, height: rowH)))
        }
        let r = Self.rows(page)
        for i in 0..<2 {
            let start = (w - CGFloat(r[i].count) * unit) / 2
            for (j, c) in r[i].enumerated() {
                let x = start + CGFloat(j) * unit
                add(.char(c), x, unit, i, from: j == 0 ? 0 : nil, to: j == r[i].count - 1 ? w : nil)
            }
        }
        // Third row: a wide key at each end, letters in between.
        let wide = unit * 1.32, middle = unit * 7, start = (w - middle) / 2, each = middle / CGFloat(r[2].count)
        add(page == .letters ? .shift : page == .numbers ? .symbols : .numbers, side, wide, 2, from: 0, to: start)
        for (j, c) in r[2].enumerated() { add(.char(c), start + CGFloat(j) * each, each, 2) }
        add(.delete, w - side - wide, wide, 2, from: start + middle, to: w)
        // Bottom row.
        let end = unit * 2.5, small = unit * 1.25
        var x = side
        add(page == .letters ? .numbers : .letters, x, small, 3, from: 0); x += small
        if globe { add(.globe, x, small, 3); x += small }
        add(.emoji, x, small, 3); x += small
        add(.space, x, w - side - end - x, 3)
        add(.enter, w - side - end, end, 3, to: w)
    }

    func key(at p: CGPoint) -> Spot? { spots.first { $0.touch.contains(p) } }
}
