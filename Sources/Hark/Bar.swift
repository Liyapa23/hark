import AppKit
import SwiftUI

/// The small glass bar at the bottom of the screen. It never takes focus and never catches clicks.
@MainActor
final class BarPanel {
    private let panel: NSPanel
    private let model: Model
    init(model: Model) {
        self.model = model
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 620, height: 90), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: BarView(model: model))
        watch()
    }
    var isShowing: Bool { panel.isVisible }
    private func watch() {
        withObservationTracking { _ = model.phase } onChange: { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.update(); self?.watch() } } }
    }
    private func update() {
        if model.phase == .idle { hide(); return }
        guard !panel.isVisible else { return }
        let at = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(at) } ?? NSScreen.main
        if let f = screen?.visibleFrame { panel.setFrameOrigin(.init(x: f.midX - 310, y: f.minY + 14)) }
        panel.orderFrontRegardless()
    }
    private func hide() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [self] in if model.phase == .idle { panel.orderOut(nil) } } }
}

struct BarView: View {
    let model: Model
    var body: some View {
        HStack(spacing: 14) {
            switch model.phase {
            case .note(let s):
                Text(s).font(.system(size: 14, weight: .medium)).lineLimit(1)
            default:
                Level(level: model.phase == .listening ? model.level : 0)
                if !model.words.isEmpty {
                    // Newest words stay in view; older ones run off to the left.
                    Text(tail(model.words)).font(.system(size: 14)).lineLimit(1).truncationMode(.head)
                }
                if model.tidying { Tag("Tidy") }
                if model.handsFree { Tag("Press \(model.talkKey.short) to finish") }
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18).frame(minHeight: 42)
        .glassEffect(.regular, in: .capsule)
        .opacity(model.phase == .idle ? 0 : 1)
        .animation(.easeOut(duration: 0.14), value: model.phase == .idle)
        .frame(width: 620, height: 90, alignment: .bottom)
    }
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
