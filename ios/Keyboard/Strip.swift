import Observation
import SwiftUI

/// What the strip above the keys, and the black plate over them, are showing.
@Observable
final class StripState {
    var talk = KeyboardTalk.State.ready
    var level = 0.0
    var words = ""
    var began: Date?
    var style = "formal"
    var canUndo = false
    var canRepeat = false
    /// The word being typed, when it looks like a slip.
    var fix: Fixer.Fix?
    @ObservationIgnored var speak: ((@escaping (URL) -> Void) -> Void) = { _ in }
    @ObservationIgnored var finish = {}
    @ObservationIgnored var cancel = {}
    @ObservationIgnored var undo = {}
    @ObservationIgnored var again = {}
    @ObservationIgnored var choose: (String) -> Void = { _ in }
    @ObservationIgnored var take: (String) -> Void = { _ in }
    static let styles = [("formal", "Formal"), ("casual", "Casual"), ("veryCasual", "Very casual"), ("excited", "Excited")]
}

struct StripView: View {
    let s: StripState
    @State private var choosing = false
    @Environment(\.openURL) private var openURL
    var body: some View {
        HStack(spacing: 8) {
            switch s.talk {
            case .locked:
                VStack(alignment: .leading, spacing: 1) {
                    Text("To speak, switch on Full Access").font(.system(size: 14, weight: .semibold))
                    Text("Settings, Apps, Hark, Keyboards").font(.system(size: 12)).foregroundStyle(Look.soft)
                }.lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 8)
                Spacer()
            case .problem(let why, _):
                Text(why).font(.system(size: 14, weight: .medium)).lineLimit(2).minimumScaleFactor(0.8).padding(.leading, 8)
                Spacer(); speak
            default:
                if let f = s.fix, !waiting {
                    HStack(spacing: 6) {
                        chip("“\(f.typed)”", f.typed, false, "Keep \(f.typed)")
                        if let b = f.best { chip(b, b, true, "Change to \(b)") }
                        ForEach(f.others, id: \.self) { chip($0, $0, false, "Change to \($0)") }
                    }.frame(maxWidth: .infinity)
                    speak
                } else if choosing {
                    ForEach(StripState.styles, id: \.0) { id, name in
                        Button { s.choose(id); choosing = false } label: {
                            Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 36)
                                .foregroundStyle(s.style == id ? Look.plate : Look.ink).background(s.style == id ? Look.ink : Look.ink.opacity(0.07), in: .capsule).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                } else {
                    Button { choosing = true } label: {
                        HStack(spacing: 4) { Text(StripState.styles.first { $0.0 == s.style }?.1 ?? "Formal"); Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)) }
                            .font(.system(size: 14, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 38).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel("Style").accessibilityValue(s.style)
                    Spacer(minLength: 0)
                    icon("arrow.uturn.backward", "Undo the last dictation", s.canUndo, s.undo)
                    icon("text.insert", "Put the last dictation in again", s.canRepeat, s.again)
                    speak
                }
            }
        }
        .foregroundStyle(Look.ink).padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// The one on a white plate goes in by itself at the next space.
    private func chip(_ t: String, _ w: String, _ next: Bool, _ l: String) -> some View {
        Button { s.take(w) } label: {
            Text(t).font(.system(size: 15, weight: next ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.65).padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 36)
                .foregroundStyle(Look.ink).background(next ? Color(uiColor: Look.uiKey) : Look.ink.opacity(0.01), in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(l)
    }
    private var waiting: Bool { switch s.talk { case .opening, .asking: true; default: false } }
    private var speak: some View {
        Button { s.speak { openURL($0) } } label: {
            HStack(spacing: 8) {
                if waiting { ProgressView().tint(Look.plate).controlSize(.small) } else { Bars(level: 1, height: 17, still: true) }
                Text("Speak").font(.system(size: 15, weight: .semibold))
            }.foregroundStyle(Look.plate).padding(.horizontal, 16).frame(height: 38).background(Look.ink, in: .capsule).contentShape(.capsule)
        }.buttonStyle(.plain).fixedSize().accessibilityLabel("Speak")
    }
    private func icon(_ n: String, _ l: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: n).font(.system(size: 16, weight: .medium)).frame(width: 40, height: 38).contentShape(.rect) }.buttonStyle(.plain).opacity(on ? 1 : 0.28).disabled(!on).accessibilityLabel(l)
    }
}

/// Covers the keys while you speak: big enough to read, with two buttons that cannot be confused.
struct ListenPlate: View {
    let s: StripState
    let low: Bool
    private var writing: Bool { if case .working = s.talk { true } else { false } }
    var body: some View {
        VStack(alignment: .leading, spacing: low ? 6 : 12) {
            HStack(spacing: 12) {
                Bars(level: writing ? 0 : s.level, height: low ? 22 : 28)
                if writing { Text("Writing it down").font(.system(size: low ? 18 : 24, weight: .semibold)) }
                else if let b = s.began { TimelineView(.periodic(from: b, by: 1)) { t in let n = max(0, Int(t.date.timeIntervalSince(b))); Text(String(format: "%d:%02d", n / 60, n % 60)).font(.system(size: low ? 22 : 28, weight: .semibold)).tracking(-0.8).monospacedDigit() } }
                Spacer()
            }
            ScrollViewReader { r in
                ScrollView {
                    Text(s.words.isEmpty ? (writing ? " " : "Say something") : s.words).font(.system(size: low ? 17 : 20, design: .serif).italic()).lineSpacing(2).opacity(s.words.isEmpty ? 0.45 : 1).frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }.scrollIndicators(.hidden).onChange(of: s.words) { r.scrollTo("end", anchor: .bottom) }
            }.frame(maxHeight: .infinity)
            HStack(spacing: 10) {
                Button(action: s.cancel) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: low ? 64 : 76, height: low ? 42 : 54).background(.white.opacity(0.13), in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).accessibilityLabel("Cancel")
                Button(action: s.finish) {
                    Group { if writing { ProgressView().tint(.black) } else { HStack(spacing: 8) { Image(systemName: "checkmark"); Text("Finish") }.font(.system(size: 17, weight: .semibold)) } }
                        .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: low ? 42 : 54).background(Look.onBlack, in: .capsule).contentShape(.capsule)
                }.buttonStyle(.plain).disabled(writing).accessibilityLabel("Finish")
            }
        }
        .foregroundStyle(Look.onBlack).padding(low ? 12 : 16)
        .background(Color(red: 0.03, green: 0.03, blue: 0.03), in: .rect(cornerRadius: 22)).padding(.horizontal, 5).padding(.vertical, 4)
    }
}
