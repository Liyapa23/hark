import AppKit
// Draws the app icon: five stone bars on black. Usage: swift icon.swift out.iconset
let dir = CommandLine.arguments[1]; try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let s = CGFloat(px) / 1024
    NSColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 186 * s, yRadius: 186 * s).fill()
    NSColor(srgbRed: 0.91, green: 0.91, blue: 0.90, alpha: 1).setFill()
    for (i, h) in [200, 370, 480, 310, 180].enumerated() {
        let w = 54 * s, H = CGFloat(h) * s
        NSBezierPath(roundedRect: NSRect(x: (512 + CGFloat(i - 2) * 106) * s - w / 2, y: 512 * s - H / 2, width: w, height: H), xRadius: w / 2, yRadius: w / 2).fill()
    }
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(n).png"))
}
