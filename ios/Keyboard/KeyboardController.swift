// Cleaner.swift and Style.swift are built straight into the keyboard, so it never loads the speech or writing frameworks.
import SwiftUI
import UIKit

/// The view behind the keys. Being an input view lets it make the normal key click.
final class Board: UIInputView, UIInputViewAudioFeedback { var enableInputClicksWhenVisible: Bool { true } }

final class KeyboardController: UIInputViewController {
    private let me = UUID()
    private let keys = KeysView()
    private let strip = StripState()
    private var stripHost: UIHostingController<StripView>!
    private var plateHost: UIHostingController<ListenPlate>?
    private var height: NSLayoutConstraint!, stripHeight: NSLayoutConstraint!
    private var talk = KeyboardTalk()
    private var wire: Wire?
    private var clock: Timer?
    private let bump = UIImpactFeedbackGenerator(style: .light)
    private var clicks = true, haptics = true
    private var lastSpace: Date?
    /// Kept only in memory, only to put it in again or take it back out.
    private var lastText: String?, lastInsert: String?
    private var wantsAgain: UUID?

    private var field: String { textDocumentProxy.documentIdentifier.uuidString }
    private var low: Bool { traitCollection.verticalSizeClass == .compact }

    override func viewDidLoad() {
        super.viewDidLoad()
        let board = Board(frame: .zero, inputViewStyle: .keyboard); board.allowsSelfSizing = true
        // iOS sets the width. Only the height is ours.
        board.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        inputView = board
        stripHost = UIHostingController(rootView: StripView(s: strip)); stripHost.safeAreaRegions = []
        addChild(stripHost)
        for v in [stripHost.view!, keys] { v.translatesAutoresizingMaskIntoConstraints = false; board.addSubview(v) }
        stripHost.didMove(toParent: self)
        // iOS passes touches straight through anything fully clear in a keyboard, such as the middle of an icon
        // or the gap between two keys. This is too faint to see and enough to be touched.
        let touchable = UIColor(white: 0.5, alpha: 0.01)
        stripHost.view.backgroundColor = touchable; keys.backgroundColor = touchable
        height = board.heightAnchor.constraint(equalToConstant: 270); height.priority = .init(999)
        stripHeight = stripHost.view.heightAnchor.constraint(equalToConstant: 48)
        let g = board.safeAreaLayoutGuide
        NSLayoutConstraint.activate([height, stripHeight,
            stripHost.view.topAnchor.constraint(equalTo: board.topAnchor), stripHost.view.leadingAnchor.constraint(equalTo: g.leadingAnchor), stripHost.view.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            keys.topAnchor.constraint(equalTo: stripHost.view.bottomAnchor), keys.leadingAnchor.constraint(equalTo: g.leadingAnchor), keys.trailingAnchor.constraint(equalTo: g.trailingAnchor), keys.bottomAnchor.constraint(equalTo: board.bottomAnchor)])
        size()
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (c: KeyboardController, _) in c.size(); c.draw() }
        connectKeys(); connectStrip()
    }
    private func size() { height.constant = low ? 196 : 270; stripHeight.constant = low ? 42 : 48 }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let open = hasFullAccess
        if open, wire == nil { wire = Wire.shared(); wire?.watch(.status) { [weak self] in self?.look() } }
        if open { Common.keyboardSeen = .now; clicks = Common.clicks; haptics = Common.haptics; strip.style = Common.style }
        _ = talk.handle(.status(wire?.status()), now: .now)
        run(.shown(field: field, access: open && wire != nil))
        clock?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); clock = t
        here(); draw(); refresh()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clock?.invalidate(); clock = nil
        run(.hidden(field: field))
    }
    deinit { clock?.invalidate() }

    // MARK: Talking
    private func tick() { guard wire != nil else { return }; look(); run(.tick); here() }
    private var lastHere = Date.distantPast
    private func here() {
        guard clock != nil, let id = talk.hereFor, Date().timeIntervalSince(lastHere) > 0.4 else { return }
        lastHere = .now; wire?.put(Here(id: id, board: me, at: lastHere))
    }
    /// Reads what the app last said, and the text if it is ready.
    private func look() {
        guard let wire else { return }
        if let id = wantsAgain, let a = wire.takeAnswer(id) { wantsAgain = nil; put(a.text) }
        // A keyboard that has been put away must not swallow text meant for the one on screen.
        if clock != nil, let id = talk.state.id, let a = wire.takeAnswer(id) { run(.answer(a)) }
        run(.status(wire.status()))
    }
    private func run(_ e: KeyboardTalk.Event, open: ((URL) -> Void)? = nil) {
        let was = talk.state
        for d in talk.handle(e, now: .now) {
            switch d {
            case .send(let kind, let id, let f): wire?.send(Ask(id: id, kind: kind, at: .now, board: me, field: f))
            case .openApp: openHark(open)
            case .insert(let t): put(t); feel(1)
            }
        }
        if talk.state != was { draw() }
        if let s = talk.status, let id = talk.state.id, s.id == id {
            if strip.level != s.level { strip.level = s.level }
            if strip.words != s.words { strip.words = s.words }
            if strip.began != s.began { strip.began = s.began }
        }
        let can = wire != nil && (lastText != nil || talk.status?.isAlive(.now) == true)
        if strip.canRepeat != can { strip.canRepeat = can }
    }
    private func openHark(_ other: ((URL) -> Void)?) {
        let u = URL(string: "hark://listen")!
        // Apple's own way first. Where a keyboard is refused that, the button's link does it.
        guard let c = extensionContext else { other?(u); return }
        c.open(u) { ok in if !ok { DispatchQueue.main.async { other?(u) } } }
    }
    private func draw() {
        strip.talk = talk.state
        let over = switch talk.state { case .listening, .working: true; default: false }
        if over {
            let root = ListenPlate(s: strip, low: low)
            if let plateHost { plateHost.rootView = root } else {
                let h = UIHostingController(rootView: root); h.view.backgroundColor = .clear; h.safeAreaRegions = []
                addChild(h); h.view.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(h.view)
                let g = view.safeAreaLayoutGuide
                NSLayoutConstraint.activate([h.view.topAnchor.constraint(equalTo: view.topAnchor), h.view.bottomAnchor.constraint(equalTo: view.bottomAnchor), h.view.leadingAnchor.constraint(equalTo: g.leadingAnchor), h.view.trailingAnchor.constraint(equalTo: g.trailingAnchor)])
                h.didMove(toParent: self); plateHost = h
            }
        } else {
            strip.words = ""; strip.level = 0
            if let h = plateHost { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent(); plateHost = nil }
        }
        stripHost.view.isHidden = over; keys.isHidden = over
    }
    private func put(_ t: String) {
        let s = Cleaner.fit(t, after: textDocumentProxy.documentContextBeforeInput)
        textDocumentProxy.insertText(s)
        lastText = t; lastInsert = s; refresh()
    }
    private func connectStrip() {
        strip.speak = { [weak self] open in guard let self else { return }; self.feel(1); self.look(); self.run(.talk(UUID(), field: self.field), open: open) }
        strip.finish = { [weak self] in self?.feel(1); self?.run(.finish) }
        strip.cancel = { [weak self] in self?.feel(0.6); self?.run(.cancel) }
        strip.choose = { [weak self] s in self?.feel(0.6); if self?.wire != nil { Common.style = s }; self?.strip.style = s }
        strip.undo = { [weak self] in
            guard let self, let t = self.lastInsert, let n = Typing.undoCount(inserted: t, before: self.textDocumentProxy.documentContextBeforeInput) else { return }
            self.feel(0.6); for _ in 0..<n { self.textDocumentProxy.deleteBackward() }
            self.lastInsert = nil; self.refresh()
        }
        strip.again = { [weak self] in
            guard let self else { return }; self.feel(0.6)
            if let t = self.lastText { self.put(t); return }
            // A fresh keyboard remembers nothing, so it asks the app for the latest one.
            let id = UUID(); self.wantsAgain = id; self.wire?.send(Ask(id: id, kind: .again, at: .now, board: self.me))
        }
    }

    // MARK: Typing
    private func connectKeys() {
        keys.onDown = { [weak self] _ in guard let self else { return }; if self.clicks { UIDevice.current.playInputClick() }; self.feel(0.5) }
        keys.onKey = { [weak self] k, t in self?.typed(k, t) }
        keys.onDeleteRepeat = { [weak self] n in
            guard let self else { return }
            let p = self.textDocumentProxy; for _ in 0..<Typing.deleteStep(before: p.documentContextBeforeInput, repeats: n) { p.deleteBackward() }
            if n % 2 == 0 { self.feel(0.4) }; self.refresh()
        }
        keys.onSlide = { [weak self] n in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: n); self?.feel(0.4) }
        keys.onShiftTwice = { [weak self] in self?.keys.shift = .lock }
        keys.onGlobe = { [weak self] v, e in self?.handleInputModeList(from: v, with: e) }
    }
    private func typed(_ k: Key, _ t: String?) {
        let p = textDocumentProxy
        switch k {
        case .char:
            guard let t else { return }
            p.insertText(t); lastSpace = nil
            if keys.page != .letters, Typing.returnsToLetters(after: t) { keys.page = .letters }
        case .space:
            if Typing.spaceMakesStop(before: p.documentContextBeforeInput, sinceLastSpace: lastSpace.map { Date().timeIntervalSince($0) }) { p.deleteBackward(); p.insertText(". "); lastSpace = nil }
            else { p.insertText(" "); lastSpace = .now }
            keys.page = .letters
        case .delete: p.deleteBackward(); lastSpace = nil
        case .enter: p.insertText("\n"); lastSpace = nil
        case .shift: keys.shift = keys.shift == .off ? .once : .off; return
        case .letters: keys.page = .letters
        case .numbers: keys.page = .numbers; return
        case .symbols: keys.page = .symbols; return
        case .globe: return
        }
        refresh()
    }
    override func textDidChange(_ input: UITextInput?) { super.textDidChange(input); refresh() }
    override func selectionDidChange(_ input: UITextInput?) { super.selectionDidChange(input); refresh() }

    private func refresh() {
        let p = textDocumentProxy, before = p.documentContextBeforeInput
        keys.globe = needsInputModeSwitchKey
        keys.enterLabel = Typing.returnLabel(p.returnKeyType?.rawValue ?? 0)
        keys.enterOn = !(p.enablesReturnKeyAutomatically ?? false) || p.hasText
        let look: UIUserInterfaceStyle = p.keyboardAppearance == .dark ? .dark : .unspecified
        if view.overrideUserInterfaceStyle != look { view.overrideUserInterfaceStyle = look }
        if keys.shift != .lock { keys.shift = Typing.wantsCapital(before: before, capitals(p.autocapitalizationType)) ? .once : .off }
        let undo = lastInsert.map { Typing.undoCount(inserted: $0, before: before) != nil } ?? false
        if strip.canUndo != undo { strip.canUndo = undo }
        if lastText != nil, wire != nil, !strip.canRepeat { strip.canRepeat = true }
    }
    private func capitals(_ t: UITextAutocapitalizationType?) -> Typing.Capitals {
        guard let t else { return .sentences }
        switch t { case .none: return .none; case .words: return .words; case .allCharacters: return .all; default: return .sentences }
    }
    private func feel(_ strength: CGFloat) { guard haptics, hasFullAccess else { return }; bump.impactOccurred(intensity: strength) }
}
