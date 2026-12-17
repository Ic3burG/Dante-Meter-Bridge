// Draws the app icon (a row of level meters) as a 1024 px PNG.
// Usage: make-icon <output.png>

import AppKit

let size = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

func color(_ hex: Int) -> NSColor {
    NSColor(deviceRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: color(0x0b0d11), ending: color(0x2a3142))!.draw(in: tile, angle: 90)

let segments = 10
let levels = [6, 9, 7, 10, 5]
let width: CGFloat = 92, gap: CGFloat = 32, height: CGFloat = 44, spacing: CGFloat = 14
let left = (1024 - CGFloat(levels.count) * width - CGFloat(levels.count - 1) * gap) / 2
let bottom = (1024 - CGFloat(segments) * height - CGFloat(segments - 1) * spacing) / 2

for (column, level) in levels.enumerated() {
    for row in 0..<segments {
        let lit = row >= 9 ? 0xff453a : row >= 8 ? 0xff9f0a : row >= 6 ? 0xffd60a : 0x30d158
        (row < level ? color(lit) : color(0x353d4f)).setFill()
        NSBezierPath(roundedRect: NSRect(x: left + CGFloat(column) * (width + gap), y: bottom + CGFloat(row) * (height + spacing),
                                         width: width, height: height), xRadius: 10, yRadius: 10).fill()
    }
}

NSGraphicsContext.current!.flushGraphics()
try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
