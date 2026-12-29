import AppKit
import HarkCore
import SwiftUI

enum BarEdge: String, CaseIterable, Identifiable { case bottom, left, right
    var id: String { rawValue }
    var name: String { switch self { case .bottom: "Bottom"; case .left: "Left"; case .right: "Right" } } }

/// The small bar at the edge of the screen. It never takes focus from the app you are typing in.
@MainActor
final class BarPanel {
    private final class Host: NSHostingView<BarView> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }
    private let panel: NSPanel, model: Model
    private var size = CGSize(width: 60, height: 40), timer: Timer?, screen: NSScreen?

    init(model: Model) {
        self.model = model
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 60, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let h = Host(rootView: BarView(model: model, resized: { [weak self] s in self?.size = s; self?.place() }, dropped: { [weak self] in self?.drop() }))
        h.sizingOptions = []; panel.contentView = h
        // Follows the mouse to another screen, and comes back when "Hide for 1 hour" is over.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        watch(); update()
    }
    var isShowing: Bool { panel.isVisible }
    private var resting: Bool { model.phase == .idle }
    private func watch() {
        withObservationTracking { _ = (model.phase, model.showBar, model.barHiddenUntil, model.barEdge, model.ready) } onChange: { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(); self?.watch() } } }
    }
    private func tick() {
        if let t = model.barHiddenUntil, t < Date() { model.barHiddenUntil = nil }
        if resting, panel.isVisible, NSEvent.pressedMouseButtons == 0, under() != screen { place() }
    }
    private func under() -> NSScreen? { let at = NSEvent.mouseLocation; return NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main }
    private func update() {
        if resting, !model.showBar || !model.ready || model.barHiddenUntil != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [self] in if resting, !model.showBar || !model.ready || model.barHiddenUntil != nil { panel.orderOut(nil) } }; return
        }
        place(); if !panel.isVisible { panel.orderFrontRegardless() }
    }
    private func place() {
        if resting || screen == nil || !panel.isVisible { screen = under() }
        guard let f = screen?.visibleFrame else { return }
        let x: CGFloat = switch model.barEdge { case .bottom: f.midX - size.width / 2; case .left: f.minX + 4; case .right: f.maxX - size.width - 4 }
        let y: CGFloat = model.barEdge == .bottom ? f.minY + 6 : f.midY - size.height / 2
        panel.setFrame(.init(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
    }
    /// After dragging, it goes to the nearest of the three edges.
    private func drop() {
        guard let s = under() else { return }
        let at = NSEvent.mouseLocation, f = s.visibleFrame
        let d: [(BarEdge, CGFloat)] = [(.left, at.x - f.minX), (.right, f.maxX - at.x), (.bottom, at.y - f.minY)]
        model.barEdge = d.min { $0.1 < $1.1 }!.0; screen = s; place()
    }
}

struct BarView: View {
    let model: Model
    var resized: (CGSize) -> Void = { _ in }
    var dropped: () -> Void = {}
    @State private var over = false
    var body: some View {
        content
            .foregroundStyle(.primary)
            .animation(.easeOut(duration: 0.14), value: model.phase)
            .animation(.easeOut(duration: 0.14), value: over)
            .padding(8).fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
            .onHover { over = $0 }
            .contextMenu {
                Button("Open Hark") { model.openWindow() }
                Button("Open scratchpad") { model.openNotes() }
                Divider()
                Button("Hide for 1 hour") { model.barHiddenUntil = Date(timeIntervalSinceNow: 3600) }
                Button("Hide until I speak") { model.showBar = false }
            }
    }
    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            Button { model.keys.send(.clickStart) } label: {
                HStack(spacing: 8) {
                    HStack(spacing: 3) { ForEach(0..<5, id: \.self) { _ in Circle().frame(width: 3, height: 3) } }
                    if over { Text("Click, or hold \(model.talkKey.short)").font(.system(size: 12, weight: .medium)).fixedSize() }
                }.padding(.horizontal, 12).frame(height: over ? 30 : 16).contentShape(.capsule)
            }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).accessibilityLabel("Start dictation")
                .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { _ in dropped() })
        case .note(let s): capsule { Text(s).font(.system(size: 14, weight: .medium)).lineLimit(1) }
        case .cancelled: capsule { Text("Cancelled").font(.system(size: 14, weight: .medium)); small("Undo") { model.undoCancel() } }
        case .rewritten: capsule { Text("Done").font(.system(size: 14, weight: .medium)); small("See changes") { model.showChanges() } }
        case .working(let s): capsule { ProgressView().controlSize(.small); Text(s).font(.system(size: 14, weight: .medium)); Tag("Esc to stop") }
        case .listening, .finishing:
            capsule {
                if model.handsFree { round("xmark", "Cancel") { model.keys.send(.clickCancel) } }
                Level(level: model.phase == .listening ? model.level : 0)
                // Newest words stay in view; older ones run off to the left.
                if !model.words.isEmpty { Text(tail(model.words)).font(.system(size: 14)).lineLimit(1).truncationMode(.head) }
                if model.commanding { Tag("Command") }
                if model.tidying { Tag("Tidy") }
                if model.minuteLeft { Tag("1 minute left") }
                if model.handsFree { round("checkmark", "Finish") { model.keys.send(.clickFinish) } }
            }
        }
    }
    private func capsule<C: View>(@ViewBuilder _ c: () -> C) -> some View { HStack(spacing: 14, content: c).padding(.horizontal, 16).frame(minHeight: 42).glassEffect(.regular, in: .capsule) }
    private func small(_ t: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Text(t).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).frame(height: 26).background(.primary.opacity(0.1), in: .capsule).contentShape(.capsule) }.buttonStyle(.plain) }
    private func round(_ icon: String, _ what: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26).background(.primary.opacity(0.1), in: .circle).contentShape(.circle) }.buttonStyle(.plain).accessibilityLabel(what).help(what) }
    private func tail(_ s: String) -> String { s.count > 58 ? "…" + s.suffix(56) : s }
    private struct Tag: View { let s: String; init(_ s: String) { self.s = s }
        var body: some View { Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).fixedSize() } }
}

/// Five bars that follow the voice.
struct Level: View {
    let level: Float
    private let shape: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]
    var body: some View {
        let v = CGFloat(min(1, max(0, (log10(max(level, 0.0005)) + 3) / 2.2)))
        HStack(spacing: 3) { ForEach(0..<5, id: \.self) { i in Capsule().fill(.primary).frame(width: 3, height: 4 + 18 * v * shape[i]) } }
            .frame(height: 22).animation(.linear(duration: 0.07), value: level)
    }
}
