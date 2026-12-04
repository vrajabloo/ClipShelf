import AppKit
import Testing
@testable import ClipShelf

@Suite("Menu-bar icon")
@MainActor
struct MenuBarIconTests {
    /// Renders the icon at `scale` pixels per point and returns how opaque it
    /// is at a point, in the icon's own coordinates (origin bottom left).
    private func opacity(at point: NSPoint, scale: Int) -> CGFloat {
        let image = MenuBarIcon.image()
        let width = Int(image.size.width) * scale
        let height = Int(image.size.height) * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        bitmap.size = image.size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        let x = Int(point.x * CGFloat(scale))
        let y = height - 1 - Int(point.y * CGFloat(scale))
        return bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
    }

    @Test func isATemplateSoTheMenuBarCanTintIt() {
        let image = MenuBarIcon.image()
        #expect(image.isTemplate)
        #expect(image.size == MenuBarIcon.size)
        #expect(image.accessibilityDescription == AppInfo.name)
    }

    @Test func fitsTheMenuBar() {
        // The menu bar is 24 points high at its smallest.
        #expect(MenuBarIcon.size.height <= 22)
        #expect(MenuBarIcon.size.width <= 22)
    }

    @Test(arguments: [1, 2])
    func drawsTheClipboardAndItsItems(scale: Int) {
        // Solid: the outline, the clip, the newest item, an older item.
        #expect(opacity(at: NSPoint(x: 3.25, y: 9.25), scale: scale) > 0.9)
        #expect(opacity(at: NSPoint(x: 7.25, y: 16.25), scale: scale) > 0.9)
        #expect(opacity(at: NSPoint(x: 10.25, y: 11.25), scale: scale) > 0.9)
        #expect(opacity(at: NSPoint(x: 10.25, y: 7.25), scale: scale) > 0.9)

        // Clear: outside the board, between two items, and the gap that
        // separates the clip from the outline.
        #expect(opacity(at: NSPoint(x: 0.75, y: 0.75), scale: scale) < 0.05)
        #expect(opacity(at: NSPoint(x: 10.25, y: 8.75), scale: scale) < 0.05)
        #expect(opacity(at: NSPoint(x: 5.25, y: 16.75), scale: scale) < 0.05)
    }

    @Test func theClipHasAHoleOnRetinaDisplays() {
        #expect(opacity(at: NSPoint(x: 10.25, y: 18.25), scale: 2) < 0.2)
    }
}
