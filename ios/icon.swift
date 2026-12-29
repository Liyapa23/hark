import AppKit
// Draws the iPhone icon: the same five stone bars as the Mac. Usage: swift icon.swift App/Assets.xcassets/AppIcon.appiconset
let dir = CommandLine.arguments[1]
func draw(_ name: String, ground: NSColor?, bars: NSColor) {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: ground == nil ? 4 : 3, hasAlpha: ground == nil, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: ground == nil ? 32 : 32)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    if let ground { ground.setFill(); NSRect(x: 0, y: 0, width: 1024, height: 1024).fill() }
    bars.setFill()
    for (i, h) in [200, 370, 480, 310, 180].enumerated() {
        let k: CGFloat = 1.18, w = 54 * k, H = CGFloat(h) * k
        NSBezierPath(roundedRect: NSRect(x: 512 + CGFloat(i - 2) * 106 * k - w / 2, y: 512 - H / 2, width: w, height: H), xRadius: w / 2, yRadius: w / 2).fill()
    }
    NSGraphicsContext.current?.flushGraphics()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
}
let stone = NSColor(srgbRed: 0.91, green: 0.91, blue: 0.90, alpha: 1)
draw("light", ground: NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1), bars: stone)
draw("dark", ground: nil, bars: stone)
draw("tinted", ground: .black, bars: .white)
