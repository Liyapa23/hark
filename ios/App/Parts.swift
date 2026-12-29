import HarkCore
import SwiftUI

struct Plate<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.plate, in: .rect(cornerRadius: 18)).clipShape(.rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Look.hair, lineWidth: 0.5))
    }
}
struct Hair: View { var body: some View { Rectangle().fill(Look.hair).frame(height: 0.5) } }

struct Caption: View {
    let t: String; init(_ t: String) { self.t = t }
    var body: some View { Text(t).font(.subheadline.weight(.medium)).foregroundStyle(Look.soft).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).accessibilityAddTraits(.isHeader) }
}

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var on
    var wide = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.subheadline.weight(.semibold)).foregroundStyle(Look.plate).padding(.horizontal, 16).frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 50 : 38)
            .background(Look.ink.opacity(on ? (c.isPressed ? 0.75 : 1) : 0.3), in: .capsule).contentShape(.capsule)
    }
}
struct QuietButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.subheadline.weight(.medium)).foregroundStyle(Look.ink).padding(.horizontal, 14).frame(minHeight: 38)
            .background(Look.ink.opacity(c.isPressed ? 0.14 : 0.07), in: .capsule).contentShape(.capsule)
    }
}

/// A page with the shared ground, width and spacing.
struct PageFrame: ViewModifier {
    func body(content: Content) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28).frame(maxWidth: 640).frame(maxWidth: .infinity) }
            .background(Look.ground).scrollDismissesKeyboard(.interactively)
    }
}
extension View { func page() -> some View { modifier(PageFrame()) } }

struct Empty: View {
    let title: String, why: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).font(.title3.weight(.semibold)).foregroundStyle(Look.ink); Text(why).font(.body).foregroundStyle(Look.soft) }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 8)
    }
}

/// A short message that slides in at the top and leaves by itself.
struct Notice: View {
    @Bindable var phone: Phone
    var body: some View {
        ZStack {
            if let n = phone.notice {
                Text(n).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22)).padding(.horizontal, 24).padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity)).onTapGesture { phone.notice = nil }
                    .task(id: n) { UIAccessibility.post(notification: .announcement, argument: n); try? await Task.sleep(for: .seconds(3.2)); if !Task.isCancelled { phone.notice = nil } }
            }
        }.animation(.snappy, value: phone.notice)
    }
}

/// Minutes and seconds since listening began.
struct Clock: View {
    let since: Date
    var body: some View { TimelineView(.periodic(from: since, by: 1)) { t in
        let s = max(0, Int(t.date.timeIntervalSince(since))); Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit() } }
}

/// The newest words, always in view.
struct Spoken: View {
    let words: String
    var size: CGFloat = 21
    var body: some View {
        ScrollViewReader { r in
            ScrollView { Text(words).font(.system(size: size, design: .serif).italic()).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading); Color.clear.frame(height: 1).id("end") }
                .scrollIndicators(.hidden).onChange(of: words) { r.scrollTo("end", anchor: .bottom) }
        }
    }
}
