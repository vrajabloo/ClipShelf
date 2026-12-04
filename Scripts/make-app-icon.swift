// Draws the app icon and writes every size the asset catalog needs.
//
//     swift Scripts/make-app-icon.swift
//
// Run it from the project folder. The icon is drawn with vector shapes, so
// each size is rendered directly rather than scaled from a larger picture.

import AppKit

let iconSet = URL(fileURLWithPath: "ClipShelf/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

/// Draws the icon on a 1024 x 1024 canvas.
func drawIcon() {
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
    func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
    func withShadow(_ shadowColor: NSColor, blur: CGFloat, y: CGFloat, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = shadowColor
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = NSSize(width: 0, height: y)
        shadow.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    // The standard macOS icon shape: a rounded square with a soft shadow,
    // inset from the canvas.
    let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = rounded(plate, 185)
    withShadow(color(0x000000, 0.3), blur: 24, y: -12) {
        color(0x2563EB).setFill()
        platePath.fill()
    }
    NSGradient(starting: color(0x60A5FA), ending: color(0x1D4ED8))?.draw(in: platePath, angle: -90)

    // The clipboard.
    let board = NSRect(x: 292, y: 212, width: 440, height: 560)
    withShadow(color(0x0B2A6B, 0.35), blur: 30, y: -14) {
        color(0xFFFFFF).setFill()
        rounded(board, 56).fill()
    }

    // Its clip.
    let clip = NSRect(x: 412, y: 716, width: 200, height: 104)
    withShadow(color(0x0B2A6B, 0.3), blur: 10, y: -4) {
        color(0x334155).setFill()
        rounded(clip, 34).fill()
    }
    color(0xFFFFFF, 0.92).setFill()
    NSBezierPath(ovalIn: NSRect(x: 484, y: 764, width: 56, height: 36)).fill()

    // Three items of history. The first is the selected one.
    let cardWidth: CGFloat = 336
    let cardHeight: CGFloat = 112
    let cardX = board.midX - cardWidth / 2
    for (index, cardY) in [CGFloat(552), 414, 276].enumerated() {
        let card = NSRect(x: cardX, y: cardY, width: cardWidth, height: cardHeight)
        if index == 0 {
            color(0xDBEAFE).setFill()
            rounded(card, 22).fill()
            let outline = rounded(card.insetBy(dx: 7, dy: 7), 16)
            outline.lineWidth = 14
            color(0x2563EB).setStroke()
            outline.stroke()
        } else {
            color(0xE2E8F0).setFill()
            rounded(card, 22).fill()
        }
        // Two lines of "text".
        color(index == 0 ? 0x2563EB : 0x94A3B8, index == 0 ? 0.85 : 0.9).setFill()
        rounded(NSRect(x: card.minX + 34, y: card.midY + 8, width: 200, height: 18), 9).fill()
        rounded(NSRect(x: card.minX + 34, y: card.midY - 26, width: 132, height: 18), 9).fill()
    }
}

func png(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    bitmap.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    drawIcon()
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    return bitmap.representation(using: .png, properties: [:])!
}

// Every slot of a macOS app icon: point size and scale.
let slots: [(points: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]

var images: [[String: String]] = []
for slot in slots {
    let pixels = slot.points * slot.scale
    let fileName = "icon_\(slot.points)x\(slot.points)\(slot.scale == 2 ? "@2x" : "").png"
    try png(pixels: pixels).write(to: iconSet.appendingPathComponent(fileName))
    images.append([
        "filename": fileName,
        "idiom": "mac",
        "scale": "\(slot.scale)x",
        "size": "\(slot.points)x\(slot.points)",
    ])
}

let contents: [String: Any] = [
    "images": images,
    "info": ["author": "xcode", "version": 1],
]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: iconSet.appendingPathComponent("Contents.json"))
print("Wrote \(slots.count) images to \(iconSet.path)")
