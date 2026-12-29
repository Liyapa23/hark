import SwiftUI
import UIKit

/// Stone and black, the same colours as Hark on the Mac. Cool greys, black ink, no accent colour.
enum Look {
    static func dual(_ l: UInt32, _ d: UInt32) -> UIColor {
        UIColor { t in
            let h = t.userInterfaceStyle == .dark ? d : l
            return UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
    }
    static let uiInk = dual(0x0A0A0A, 0xF0F0EE), uiSoft = dual(0x5D6060, 0x9FA2A2)
    static let uiKey = dual(0xFBFBFA, 0x4A4C4D), uiKeySide = dual(0xC3C6C7, 0x303233), uiPlate = dual(0xF6F6F5, 0x1E1F20)

    static let ground = Color(uiColor: dual(0xE4E5E4, 0x141516)), plate = Color(uiColor: uiPlate), ink = Color(uiColor: uiInk)
    static let soft = Color(uiColor: uiSoft), hair = Color(uiColor: dual(0xCFD1D0, 0x333536)), black = Color(uiColor: dual(0x0A0A0A, 0x050505))
    static let well = Color(uiColor: dual(0xE9EAE9, 0x2A2C2D))
    /// A switch that is on. Its knob is white, so in the dark the track is a mid grey.
    static let on = Color(uiColor: dual(0x0A0A0A, 0x7C8080))
    static let onBlack = Color(red: 0.95, green: 0.95, blue: 0.94)
}

/// The five bars from the icon. They follow the voice, and lie flat when nothing is heard.
struct Bars: View {
    var level: Double
    var height: CGFloat = 22
    var still = false
    @Environment(\.accessibilityReduceMotion) private var calm
    private static let shape: [CGFloat] = [0.42, 0.77, 1, 0.65, 0.38]
    var body: some View {
        let v = still ? 1 : CGFloat(min(1, max(0, level))), w = height * 0.112, gap = height * 0.108
        HStack(spacing: gap) {
            ForEach(0..<5, id: \.self) { i in Capsule().frame(width: w, height: max(w, height * v * Self.shape[i])) }
        }
        .frame(height: height)
        .animation(calm || still ? nil : .linear(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// Loudness as the ear judges it, 0 to 1.
func heardLevel(_ rms: Float) -> Double { Double(min(1, max(0, (log10(max(rms, 0.0005)) + 3) / 2.2))) }
