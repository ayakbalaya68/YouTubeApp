import AppKit

// Usage: swift icon.swift <out.iconset> [source.png]
// With a source image, draws it aspect-fit and centered on a transparent square.
// Without one, draws a red rounded rectangle with a white play triangle.
let out = CommandLine.arguments[1]
let source = CommandLine.arguments.count > 2 ? NSImage(contentsOfFile: CommandLine.arguments[2]) : nil

for (name, size) in [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024),
] {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx

    if let img = source {
        let margin = s * 0.04
        let box = s - 2 * margin
        let scale = min(box / img.size.width, box / img.size.height)
        let w = img.size.width * scale, h = img.size.height * scale
        img.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
    } else {
        let inset = s * 0.1
        let bg = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
        NSColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
        NSBezierPath(roundedRect: bg, xRadius: s * 0.2, yRadius: s * 0.2).fill()
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: s * 0.40, y: s * 0.32))
        tri.line(to: NSPoint(x: s * 0.40, y: s * 0.68))
        tri.line(to: NSPoint(x: s * 0.70, y: s * 0.50))
        tri.close()
        NSColor.white.setFill()
        tri.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
