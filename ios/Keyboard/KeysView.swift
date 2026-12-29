import UIKit

/// All the keys in one view. It follows every finger itself, so fast typing with two thumbs never drops a letter.
final class KeysView: UIView {
    enum Shift { case off, once, lock }
    var page = Page.letters { didSet { if page != oldValue { rebuild() } } }
    var shift = Shift.off { didSet { if shift != oldValue { paint() } } }
    var globe = false { didSet { if globe != oldValue { rebuild() } } }
    var enterLabel = "return" { didSet { if enterLabel != oldValue { paint() } } }
    var enterOn = true { didSet { if enterOn != oldValue { paint() } } }

    var onKey: ((Key, String?) -> Void)?
    var onDown: ((Key) -> Void)?
    var onDeleteRepeat: ((Int) -> Void)?
    var onSlide: ((Int) -> Void)?
    var onShiftTwice: (() -> Void)?
    var onGlobe: ((UIView, UIEvent) -> Void)?

    private var plan = KeyPlan(page: .letters, size: .zero, globe: false)
    private var caps: [Key: Cap] = [:]
    private var fingers: [UITouch: Finger] = [:]
    private var order: [UITouch] = []
    private let pop = Pop()
    private var lastShift = Date.distantPast
    private var built = CGSize.zero

    private final class Finger {
        var spot: KeyPlan.Spot, start: CGPoint
        var timer: Timer?, repeats = 0, sliding = false, slid = 0
        var choices: [String] = [], choice = 0
        var done = false
        init(_ s: KeyPlan.Spot, _ p: CGPoint) { spot = s; start = p }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true; clipsToBounds = false
        pop.isHidden = true; addSubview(pop)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: KeysView, _) in v.paint() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); if bounds.size != built { rebuild() } }

    private func rebuild() {
        built = bounds.size
        plan = KeyPlan(page: page, size: bounds.size, globe: globe)
        caps.values.forEach { $0.removeFromSuperview() }; caps = [:]
        for s in plan.spots { let c = Cap(); c.frame = s.cap; c.spot = s; c.keys = self; caps[s.key] = c; insertSubview(c, belowSubview: pop) }
        accessibilityElements = plan.spots.compactMap { caps[$0.key] }
        paint()
    }

    func text(_ k: Key) -> String? { if case .char(let c) = k { return page == .letters && shift != .off ? c.uppercased() : c }; return nil }

    private func paint() {
        let small = bounds.height < 190
        for (k, c) in caps {
            c.side = true; c.ink = false
            switch k {
            case .char: c.show(text(k), size: page == .letters ? (small ? 20 : 23) : (small ? 18 : 21)); c.side = false; c.accessibilityLabel = text(k)
            case .shift: c.show(icon: shift == .lock ? "capslock.fill" : shift == .once ? "shift.fill" : "shift"); c.side = shift == .off; c.accessibilityLabel = "Shift"; c.accessibilityValue = shift == .lock ? "Caps lock" : shift == .once ? "On" : "Off"
            case .delete: c.show(icon: "delete.left"); c.accessibilityLabel = "Delete"
            case .letters: c.show("ABC", size: 15); c.accessibilityLabel = "Letters"
            case .numbers: c.show("123", size: 15); c.accessibilityLabel = "Numbers"
            case .symbols: c.show("#+=", size: 15); c.accessibilityLabel = "Symbols"
            case .globe: c.show(icon: "globe"); c.accessibilityLabel = "Next keyboard"
            case .emoji: c.show(icon: "face.smiling"); c.accessibilityLabel = "Emoji"
            case .space: c.show("", size: 15); c.side = false; c.accessibilityLabel = "Space"
            case .enter:
                if enterLabel == "return" { c.show(icon: "return.left") } else { c.show(enterLabel, size: 15) }
                c.accessibilityLabel = enterLabel; c.ink = enterLabel != "return" && enterOn; c.alpha = enterOn ? 1 : 0.5
            }
            c.paint()
        }
    }

    // MARK: Fingers
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        for touch in t.sorted(by: { $0.timestamp < $1.timestamp }) {
            // A second finger landing finishes the first one's letter, so the order of letters is kept.
            for o in order { if let f = fingers[o], !f.done, case .char = f.spot.key, f.choices.isEmpty { commit(o) } }
            let p = touch.location(in: self)
            guard let s = plan.key(at: p) else { continue }
            let f = Finger(s, p); fingers[touch] = f; order.append(touch)
            caps[s.key]?.down = true; onDown?(s.key)
            switch s.key {
            case .char: showPop(f); waitForAccents(f)
            case .delete: send(f); f.done = true; f.timer = later(0.42) { [weak self, weak f] in if let self, let f { self.repeatDelete(f) } }
            case .shift:
                f.done = true
                if Date().timeIntervalSince(lastShift) < 0.32 { lastShift = .distantPast; onShiftTwice?() } else { lastShift = .now; onKey?(.shift, nil) }
            case .space: f.timer = later(0.4) { [weak self, weak f] in if let self, let f { f.sliding = true; f.start.x = touch.location(in: self).x; self.fade(true) } }
            case .globe: if let e, let v = caps[.globe] { onGlobe?(v, e) }
            case .letters, .numbers, .symbols, .emoji, .enter: break
            }
        }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) {
        for touch in t {
            guard let f = fingers[touch] else { continue }
            if f.spot.key == .globe { if let e, let v = caps[.globe] { onGlobe?(v, e) }; continue }
            guard !f.done else { continue }
            let p = touch.location(in: self)
            if f.sliding { let n = Int((p.x - f.start.x) / 9); if n != f.slid { onSlide?(n - f.slid); f.slid = n }; continue }
            if !f.choices.isEmpty { let n = pop.choice(at: convert(p, to: pop)); if n != f.choice { f.choice = n; pop.mark(n) }; continue }
            // Sliding onto a neighbour corrects a letter before it is typed.
            if case .char = f.spot.key, let s = plan.key(at: p), s != f.spot, case .char = s.key {
                caps[f.spot.key]?.down = false; f.spot = s; caps[s.key]?.down = true; f.timer?.invalidate(); showPop(f); waitForAccents(f)
            }
        }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
        for touch in t {
            guard let f = fingers[touch] else { continue }
            if f.spot.key == .globe, let e, let v = caps[.globe] { onGlobe?(v, e) }
            commit(touch); drop(touch)
        }
    }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { t.forEach(drop) }

    private func commit(_ touch: UITouch) {
        guard let f = fingers[touch], !f.done else { return }
        f.done = true; f.timer?.invalidate()
        if !f.sliding { send(f); hidePop() }
    }
    private func send(_ f: Finger) {
        if f.spot.key == .globe { return }
        onKey?(f.spot.key, f.choices.isEmpty ? text(f.spot.key) : f.choices[f.choice])
    }
    private func drop(_ t: UITouch) {
        guard let f = fingers.removeValue(forKey: t) else { return }
        order.removeAll { $0 == t }; f.timer?.invalidate(); if f.sliding { fade(false) }
        caps[f.spot.key]?.down = false; if fingers.isEmpty { hidePop() }
    }
    private func later(_ s: TimeInterval, _ go: @escaping () -> Void) -> Timer { let t = Timer(timeInterval: s, repeats: false) { _ in go() }; RunLoop.main.add(t, forMode: .common); return t }
    private func repeatDelete(_ f: Finger) {
        guard fingers.values.contains(where: { $0 === f }) else { return }
        f.repeats += 1; onDeleteRepeat?(f.repeats)
        f.timer = later(f.repeats > 14 ? 0.22 : 0.09) { [weak self, weak f] in if let self, let f { self.repeatDelete(f) } }
    }
    private func fade(_ on: Bool) { UIView.animate(withDuration: 0.15) { self.caps.values.forEach { $0.face.alpha = on ? 0.15 : 1 } } }

    // MARK: The letter that rises above the finger
    private func showPop(_ f: Finger) {
        guard let t = text(f.spot.key), traitCollection.verticalSizeClass != .compact else { return }
        pop.show([t], over: f.spot.cap, in: bounds); pop.isHidden = false
    }
    private func waitForAccents(_ f: Finger) {
        guard case .char(let c) = f.spot.key, Typing.accents[c] != nil else { return }
        f.timer = later(0.42) { [weak self, weak f] in
            guard let self, let f, !f.done, let all = Typing.accents[c], let own = self.text(f.spot.key) else { return }
            f.choices = [own] + all.map { self.page == .letters && self.shift != .off && $0 != "ß" ? $0.uppercased() : $0 }; f.choice = 0
            self.pop.show(f.choices, over: f.spot.cap, in: self.bounds); self.pop.isHidden = false; self.pop.mark(0)
        }
    }
    private func hidePop() { pop.isHidden = true }

    fileprivate func press(_ k: Key) { onDown?(k); onKey?(k, text(k)) }
}

/// One key.
final class Cap: UIView {
    var spot: KeyPlan.Spot?
    weak var keys: KeysView?
    let face = UIView()
    private let label = UILabel(), icon = UIImageView()
    var side = false, ink = false
    var down = false { didSet { paint() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; isAccessibilityElement = true; accessibilityTraits = .keyboardKey
        layer.cornerRadius = 8; layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOffset = CGSize(width: 0, height: 1); layer.shadowRadius = 0; layer.shadowOpacity = 0.18
        label.textAlignment = .center; label.adjustsFontSizeToFitWidth = true; label.minimumScaleFactor = 0.6; icon.contentMode = .center
        face.addSubview(label); face.addSubview(icon); addSubview(face)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { face.frame = bounds; label.frame = bounds.insetBy(dx: 2, dy: 0); icon.frame = bounds; layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 8).cgPath }
    func show(_ t: String?, size: CGFloat) { label.text = t; label.font = .systemFont(ofSize: size, weight: .regular); icon.image = nil }
    func show(icon n: String) { label.text = nil; icon.image = UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)) }
    func paint() {
        let base = ink ? Look.uiInk : side ? Look.uiKeySide : Look.uiKey
        backgroundColor = down && !ink ? (side ? Look.uiKey : Look.uiKeySide) : base
        let c = ink ? Look.uiPlate : Look.uiInk
        label.textColor = c; icon.tintColor = c
    }
    override func accessibilityActivate() -> Bool { guard let k = spot?.key else { return false }; keys?.press(k); return true }
}

/// The bubble above a pressed key, with one letter or a row of accents.
final class Pop: UIView {
    private var labels: [UILabel] = []
    override init(frame: CGRect) {
        super.init(frame: frame); isUserInteractionEnabled = false
        layer.cornerRadius = 12; layer.cornerCurve = .continuous; layer.shadowOpacity = 0.22; layer.shadowRadius = 9; layer.shadowOffset = CGSize(width: 0, height: 3)
        backgroundColor = Look.uiKey
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ t: [String], over cap: CGRect, in b: CGRect) {
        labels.forEach { $0.removeFromSuperview() }
        let one = t.count == 1, w = one ? cap.width + 16 : min(38, (b.width - 12) / CGFloat(t.count)), h: CGFloat = 50
        let total = w * CGFloat(t.count), x = min(max(2, one ? cap.midX - w / 2 : cap.midX - 19), b.width - total - 2)
        // On the top row it may cover the strip, but never leaves the keyboard, where iOS would cut it off.
        frame = CGRect(x: x, y: max(-46, cap.minY - h - 4), width: total, height: h)
        labels = t.enumerated().map { i, s in
            let l = UILabel(frame: CGRect(x: CGFloat(i) * w, y: 0, width: w, height: h).insetBy(dx: one ? 0 : 2, dy: one ? 0 : 4))
            l.text = s; l.textAlignment = .center; l.font = .systemFont(ofSize: one ? 30 : 23); l.textColor = Look.uiInk; l.layer.cornerRadius = 8; l.clipsToBounds = true; addSubview(l); return l
        }
    }
    func mark(_ n: Int) { for (i, l) in labels.enumerated() { l.backgroundColor = i == n ? Look.uiInk : .clear; l.textColor = i == n ? Look.uiPlate : Look.uiInk } }
    func choice(at p: CGPoint) -> Int { guard !labels.isEmpty else { return 0 }; return min(labels.count - 1, max(0, Int(p.x / (bounds.width / CGFloat(labels.count))))) }
}
