import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        let ratio = CGFloat(pixels) / 100
        context.scaleBy(x: ratio, y: ratio)
        let tile = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 86, height: 86), xRadius: 21, yRadius: 21)
        NSGradient(
            starting: NSColor(red: 0.42, green: 0.39, blue: 0.95, alpha: 1),
            ending: NSColor(red: 0.11, green: 0.12, blue: 0.39, alpha: 1))!.draw(in: tile, angle: -70)
        for (x, y): (CGFloat, CGFloat) in [(28, 40), (50, 64), (72, 49)] {
            NSColor.white.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: NSRect(x: x - 2, y: 23, width: 4, height: 54), xRadius: 2, yRadius: 2).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: x - 8, y: y - 5, width: 16, height: 10), xRadius: 4, yRadius: 4).fill()
        }
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        let url = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}
