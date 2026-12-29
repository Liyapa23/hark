import CoreText
import UIKit

/// The list, read from Emoji.txt the first time the page is opened.
enum EmojiList {
    /// One emoji and, for people and hands, its five skin tones.
    struct One: Equatable { var plain: String; var tones: [String] = [] }
    struct Group { var name: String, icon: String, all: [One] }
    private static let icons = ["face.smiling", "pawprint", "fork.knife", "soccerball", "car", "lightbulb", "heart", "flag"]

    static func read(_ text: String, draws: (String) -> Bool = canDraw) -> [Group] {
        text.split(separator: "\n").filter { $0.contains("\t") }.enumerated().map { i, line in
            let p = line.split(separator: "\t", maxSplits: 1)
            let all = p[1].split(separator: " ").compactMap { w -> One? in
                let new = w.first == "+", forms = (new ? w.dropFirst() : w).split(separator: ",").map(String.init)
                guard let f = forms.first, !new || draws(f) else { return nil }
                return One(plain: f, tones: Array(forms.dropFirst()))
            }
            return Group(name: String(p[0]), icon: icons[min(i, icons.count - 1)], all: all)
        }
    }
    static func load() -> [Group] { Bundle.main.url(forResource: "Emoji", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map { read($0) } ?? [] }
    /// False when this version of iOS would show an empty box, or two pictures in place of one.
    static func canDraw(_ e: String) -> Bool {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: e, attributes: [.font: UIFont(name: "AppleColorEmoji", size: 20) ?? .systemFont(ofSize: 20)]))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        var g = CGGlyph(0); CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &g); return g != 0
    }

    // Kept inside the keyboard, so they work without Full Access.
    private static let box = UserDefaults.standard
    static var recent: [String] { get { box.stringArray(forKey: "recent") ?? [] } set { box.set(newValue, forKey: "recent") } }
    static var tones: [String: String] { get { box.dictionary(forKey: "tones") as? [String: String] ?? [:] } set { box.set(newValue, forKey: "tones") } }
    static func used(_ e: String) { recent = Array(([e] + recent.filter { $0 != e }).prefix(32)) }
}

/// The emoji page: one long list to scroll, with a row of groups under it. Hold a person or a hand for skin tones.
final class EmojiView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onPick: ((String) -> Void)?
    var onLetters: (() -> Void)?
    var onDelete: ((Int) -> Void)?
    var onDown: (() -> Void)?

    private let groups: [EmojiList.Group]
    private var tones = EmojiList.tones
    private let list: UICollectionView, flow = UICollectionViewFlowLayout()
    private let bar = UIStackView(), pop = Pop()
    private var tabs: [UIButton] = []
    private var now = -1
    private var timer: Timer?, repeats = 0
    private var held: (one: EmojiList.One, choice: Int)?
    private var built = CGSize.zero
    private let low: Bool
    private let ink: EmojiInk

    init(low: Bool) {
        self.low = low
        ink = EmojiInk(size: 31, scale: UITraitCollection.current.displayScale)
        let recent = EmojiList.recent.map { EmojiList.One(plain: $0) }
        groups = (recent.isEmpty ? [] : [.init(name: "Used lately", icon: "clock", all: recent)]) + EmojiList.load()
        flow.minimumInteritemSpacing = 0; flow.minimumLineSpacing = 0
        list = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: .zero)
        list.backgroundColor = UIColor(white: 0.5, alpha: 0.01); list.dataSource = self; list.delegate = self; list.showsVerticalScrollIndicator = false
        // Drawing rows before they are needed costs memory, and iOS gives a keyboard little.
        list.isPrefetchingEnabled = false
        list.register(Cell.self, forCellWithReuseIdentifier: "e")
        list.register(Title.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "t")
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holding)); hold.minimumPressDuration = 0.35; list.addGestureRecognizer(hold)
        bar.distribution = .fill; bar.alignment = .fill
        let abc = button("ABC", nil, "Letters") { [weak self] in self?.onDown?(); self?.onLetters?() }
        let del = button(nil, "delete.left", "Delete") {}
        del.addAction(UIAction { [weak self] _ in self?.startDelete() }, for: .touchDown)
        for e in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit] { del.addAction(UIAction { [weak self] _ in self?.stopDelete() }, for: e) }
        tabs = groups.enumerated().map { i, g in button(nil, g.icon, g.name) { [weak self] in self?.go(to: i) } }
        let middle = UIStackView(arrangedSubviews: tabs); middle.distribution = .fillEqually
        [abc, middle, del].forEach(bar.addArrangedSubview)
        abc.widthAnchor.constraint(equalToConstant: 52).isActive = true; del.widthAnchor.constraint(equalToConstant: 48).isActive = true
        pop.isHidden = true
        [list, bar, pop].forEach(addSubview)
        mark(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    private func button(_ t: String?, _ icon: String?, _ label: String, _ go: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .custom, primaryAction: UIAction { _ in go() })
        b.setTitle(t, for: .normal); b.setTitleColor(Look.uiInk, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 15)
        if let icon { b.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: t == nil && icon == "delete.left" ? 17 : 15)), for: .normal) }
        b.tintColor = Look.uiInk; b.accessibilityLabel = label; b.backgroundColor = UIColor(white: 0.5, alpha: 0.01)
        return b
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != built, bounds.width > 100 else { return }
        built = bounds.size
        let h: CGFloat = low ? 36 : 44, across = max(8, (bounds.width / 46).rounded(.down)), side: CGFloat = 4
        list.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - h)
        bar.frame = CGRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
        flow.itemSize = CGSize(width: ((bounds.width - side * 2) / across * 100).rounded(.down) / 100, height: 43)
        flow.sectionInset = UIEdgeInsets(top: 0, left: side, bottom: 6, right: side); flow.headerReferenceSize = CGSize(width: bounds.width, height: 24)
        flow.invalidateLayout()
    }

    // MARK: The list
    func numberOfSections(in c: UICollectionView) -> Int { groups.count }
    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { groups[s].all.count }
    private func shown(_ o: EmojiList.One) -> String { o.tones.isEmpty ? o.plain : tones[o.plain] ?? o.plain }
    func collectionView(_ c: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let x = c.dequeueReusableCell(withReuseIdentifier: "e", for: i) as! Cell; x.show(shown(groups[i.section].all[i.item]), ink); return x
    }
    func collectionView(_ c: UICollectionView, viewForSupplementaryElementOfKind k: String, at i: IndexPath) -> UICollectionReusableView {
        let t = c.dequeueReusableSupplementaryView(ofKind: k, withReuseIdentifier: "t", for: i) as! Title; t.label.text = groups[i.section].name; return t
    }
    func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) { c.deselectItem(at: i, animated: false); onDown?(); pick(shown(groups[i.section].all[i.item])) }
    private func pick(_ e: String) { EmojiList.used(e); onPick?(e) }
    func scrollViewDidScroll(_ s: UIScrollView) {
        // The last group is short, so the bottom of the list counts as being in it.
        let end = s.contentOffset.y + s.bounds.height >= s.contentSize.height - 2
        guard s.contentSize.height > 0, s.isDragging || s.isDecelerating else { return }
        mark(end ? groups.count - 1 : (list.indexPathForItem(at: CGPoint(x: 20, y: s.contentOffset.y + 40)) ?? list.indexPathsForVisibleItems.min())?.section ?? now)
    }
    private func go(to i: Int) {
        guard groups.indices.contains(i), !groups[i].all.isEmpty else { return }
        onDown?(); list.layoutIfNeeded()
        let y = (flow.layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: i))?.frame.minY ?? 0)
        list.setContentOffset(CGPoint(x: 0, y: min(y, max(0, list.contentSize.height - list.bounds.height))), animated: false); mark(i)
    }
    private func mark(_ i: Int) {
        guard i != now else { return }; now = i
        for (n, b) in tabs.enumerated() { b.tintColor = n == i ? Look.uiInk : Look.uiSoft.withAlphaComponent(0.7); b.accessibilityTraits = n == i ? [.button, .selected] : .button }
    }

    // MARK: Skin tones
    @objc private func holding(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard let i = list.indexPathForItem(at: g.location(in: list)), let c = list.cellForItem(at: i) else { return }
            let o = groups[i.section].all[i.item]; guard !o.tones.isEmpty else { return }
            let all = [o.plain] + o.tones, n = all.firstIndex(of: shown(o)) ?? 0
            held = (o, n); list.isScrollEnabled = false; onDown?()
            pop.show(all, over: convert(c.frame, from: list), in: bounds); pop.isHidden = false; pop.mark(n)
        case .changed:
            guard let h = held else { return }
            let n = pop.choice(at: g.location(in: pop)); if n != h.choice { held?.choice = n; pop.mark(n) }
        case .ended:
            if let h = held {
                let e = ([h.one.plain] + h.one.tones)[h.choice]
                tones[h.one.plain] = h.choice == 0 ? nil : e; EmojiList.tones = tones
                UIView.performWithoutAnimation { list.reloadItems(at: list.indexPathsForVisibleItems) }
                pick(e)
            }
            letGo()
        case .cancelled, .failed: letGo()
        default: break
        }
    }
    private func letGo() { held = nil; pop.isHidden = true; list.isScrollEnabled = true }

    // MARK: Delete, once or held
    private func startDelete() { stopDelete(); onDown?(); onDelete?(0); wait(0.42) }
    private func wait(_ s: TimeInterval) {
        let t = Timer(timeInterval: s, repeats: false) { [weak self] _ in guard let self else { return }; self.repeats += 1; self.onDelete?(self.repeats); self.wait(self.repeats > 14 ? 0.22 : 0.09) }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func stopDelete() { timer?.invalidate(); timer = nil; repeats = 0 }

    private final class Cell: UICollectionViewCell {
        private let face = UIImageView()
        override init(frame: CGRect) {
            super.init(frame: frame); face.contentMode = .center; face.frame = contentView.bounds; face.autoresizingMask = [.flexibleWidth, .flexibleHeight]; contentView.addSubview(face)
            contentView.backgroundColor = UIColor(white: 0.5, alpha: 0.01); contentView.layer.cornerRadius = 9
            isAccessibilityElement = true; accessibilityTraits = .keyboardKey
        }
        func show(_ e: String, _ ink: EmojiInk) { face.image = ink.picture(e, side: 40); accessibilityLabel = e }
        required init?(coder: NSCoder) { fatalError() }
        override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? Look.uiInk.withAlphaComponent(0.12) : UIColor(white: 0.5, alpha: 0.01) } }
    }
    private final class Title: UICollectionReusableView {
        let label = UILabel()
        override init(frame: CGRect) { super.init(frame: frame); label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = Look.uiSoft; label.frame = bounds.insetBy(dx: 12, dy: 0); label.autoresizingMask = [.flexibleWidth, .flexibleHeight]; label.accessibilityTraits = .header; addSubview(label) }
        required init?(coder: NSCoder) { fatalError() }
    }
}
