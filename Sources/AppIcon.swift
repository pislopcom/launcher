import AppKit

/// Writes the Finder icon as an .iconset folder, which `iconutil` turns into an .icns file.
func renderAppIcon(to folder: String) throws {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let side = points * scale
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw(CGFloat(side))
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}
private func draw(_ side: CGFloat) {
    // Apple's icon grid: an 824-point tile on a 1024-point canvas
    let tile = NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 100 / 1024, dy: side * 100 / 1024), w = tile.width
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.62, blue: 0.58, alpha: 1), ending: NSColor(srgbRed: 0.03, green: 0.30, blue: 0.36, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: tile, xRadius: w * 0.225, yRadius: w * 0.225), angle: -90)
    // A search field with a caret, and two results
    func bar(_ x: CGFloat, _ y: CGFloat, _ bw: CGFloat, _ h: CGFloat, _ alpha: CGFloat) {
        NSColor.white.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: tile.minX + w * x, y: tile.minY + w * y, width: w * bw, height: w * h), xRadius: w * h * 0.3, yRadius: w * h * 0.3).fill()
    }
    bar(0.16, 0.56, 0.68, 0.22, 1); bar(0.16, 0.37, 0.68, 0.11, 0.55); bar(0.16, 0.21, 0.46, 0.11, 0.35)
    NSColor(srgbRed: 0.05, green: 0.42, blue: 0.45, alpha: 1).setFill()
    NSRect(x: tile.minX + w * 0.235, y: tile.minY + w * 0.605, width: w * 0.03, height: w * 0.13).fill()
}
