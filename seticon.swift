import AppKit

// Usage: swift seticon.swift <App.app> <image.png>
// Sets a Finder custom icon (like Get Info → paste). macOS shows custom icons as-is,
// without the light rounded-square background it adds to non-squircle bundle icons.
let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[2]) else {
    FileHandle.standardError.write("usage: seticon.swift <App.app> <image.png>\n".data(using: .utf8)!)
    exit(1)
}

// Center the image aspect-fit on a transparent 1024×1024 canvas.
let side: CGFloat = 1024
let canvas = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
    let box = side * 0.92
    let scale = min(box / src.size.width, box / src.size.height)
    let w = src.size.width * scale, h = src.size.height * scale
    src.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
    return true
}

if NSWorkspace.shared.setIcon(canvas, forFile: args[1], options: []) {
    print("Custom icon set on \(args[1])")
} else {
    FileHandle.standardError.write("Failed to set icon on \(args[1])\n".data(using: .utf8)!)
    exit(1)
}
