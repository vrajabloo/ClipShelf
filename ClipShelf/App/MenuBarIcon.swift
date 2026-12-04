import AppKit

/// The picture in the menu bar: a clipboard holding a short history, with the
/// newest item picked out the way the panel highlights a card. It matches the
/// app icon.
///
/// It is drawn with vector shapes on a 20 x 20 point grid, every edge on a
/// half point, so it is sharp on both standard and Retina displays. It is a
/// template image: the menu bar tints it for light, dark and highlighted
/// states.
enum MenuBarIcon {
    static let size = NSSize(width: 20, height: 20)

    /// The line weight of the clipboard's outline.
    private static let lineWidth: CGFloat = 1.5

    static func image() -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppInfo.name
        return image
    }

    private static func draw() {
        NSColor.black.set()

        // The board's outline, left open around the clip so the two read as
        // separate parts.
        NSGraphicsContext.saveGraphicsState()
        let everywhereButTheClip = NSBezierPath(rect: NSRect(origin: .zero, size: size))
        everywhereButTheClip.append(rounded(NSRect(x: 5, y: 14, width: 10, height: 6), 2))
        everywhereButTheClip.windingRule = .evenOdd
        everywhereButTheClip.addClip()
        let inset = lineWidth / 2
        let board = NSRect(x: 2.5, y: 1, width: 15, height: 16.5).insetBy(dx: inset, dy: inset)
        let outline = rounded(board, 3 - inset)
        outline.lineWidth = lineWidth
        outline.stroke()
        NSGraphicsContext.restoreGraphicsState()

        // The clip: a tab with a rounded top and a hole to hang it by.
        let tab = rounded(NSRect(x: 6, y: 15, width: 8, height: 3), 1.25).cgPath
        let top = rounded(NSRect(x: 8.25, y: 16.5, width: 3.5, height: 3), 1.5).cgPath
        let hole = CGPath(ellipseIn: CGRect(x: 9.25, y: 17.25, width: 1.5, height: 1.5), transform: nil)
        NSBezierPath(cgPath: tab.union(top).subtracting(hole)).fill()

        // The history: the newest item as a solid card, two older ones as lines.
        rounded(NSRect(x: 5.5, y: 9.5, width: 9, height: 3.5), 1.25).fill()
        rounded(NSRect(x: 5.5, y: 6.5, width: 9, height: 1.5), 0.75).fill()
        rounded(NSRect(x: 5.5, y: 4, width: 6, height: 1.5), 0.75).fill()
    }

    private static func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
}
