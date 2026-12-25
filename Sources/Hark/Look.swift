import AppKit
import SwiftUI

/// Stone and black. Cool greys, black ink, no accent colour. Glass only on controls.
enum Look {
    static func pair(_ l: UInt32, _ d: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let h = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
            return NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        })
    }
    static let ground = pair(0xE4E5E4, 0x141516), plate = pair(0xF6F6F5, 0x1E1F20), ink = pair(0x0A0A0A, 0xF0F0EE)
    static let soft = pair(0x5D6060, 0x9FA2A2), hair = pair(0xCFD1D0, 0x333536), black = pair(0x0A0A0A, 0x050505)
    static let onBlack = Color(red: 0.95, green: 0.95, blue: 0.94)
}

struct Plate<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.plate, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Look.hair, lineWidth: 0.5))
    }
}
struct Hair: View { var body: some View { Rectangle().fill(Look.hair).frame(height: 0.5) } }
struct Heading: View {
    let t: String, sub: String?
    init(_ t: String, _ sub: String? = nil) { self.t = t; self.sub = sub }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t).font(.system(size: 26, weight: .semibold)).tracking(-0.4).foregroundStyle(Look.ink)
            if let sub { Text(sub).font(.system(size: 13)).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
struct Label2: View { let t: String; init(_ t: String) { self.t = t }
    var body: some View { VStack(alignment: .leading, spacing: 8) { Hair(); Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(Look.soft) } } }

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(Look.plate).padding(.horizontal, 14).frame(height: 30)
            .background(Look.ink.opacity(on ? (c.isPressed ? 0.75 : 1) : 0.35), in: .capsule).contentShape(.capsule)
    }
}
struct QuietButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13)).foregroundStyle(Look.ink).padding(.horizontal, 12).frame(height: 28)
            .background(Look.ink.opacity(c.isPressed ? 0.12 : 0.06), in: .capsule).contentShape(.capsule)
    }
}
