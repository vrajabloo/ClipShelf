import AppKit

/// The floating window that shows the history.
///
/// It is a non-activating panel: it takes keyboard focus without making this
/// app active, so the app the user was working in stays frontmost and is
/// still the paste target when the panel closes.
final class HistoryPanel: NSPanel {
    /// The translucent, rounded backdrop. Content goes inside it.
    let backdrop = NSVisualEffectView()
    /// A hairline around the panel's edge, over the content.
    let outline = PanelOutlineView()

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.panelWidth, height: PanelMetrics.maxPanelHeight),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: true
        )

        minSize = NSSize(width: PanelMetrics.panelWidth, height: 210)
        maxSize = NSSize(width: PanelMetrics.panelWidth, height: 1600)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        // Follow the user to whatever Space or full-screen app they are in.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        title = "Clipboard History"
        setAccessibilityTitle("Clipboard History")

        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        // A mask (rather than a layer corner radius) rounds the blur itself,
        // so the window shadow follows the rounded outline.
        backdrop.maskImage = Self.roundedMask(cornerRadius: PanelMetrics.cornerRadius)
        contentView = backdrop

        outline.frame = backdrop.bounds
        outline.autoresizingMask = [.width, .height]
        backdrop.addSubview(outline)
    }

    // A borderless window refuses key status unless told otherwise.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private static func roundedMask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }
}

/// The hairline that separates the panel from what is behind it: light on a
/// dark panel, dark on a light one.
final class PanelOutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: PanelMetrics.cornerRadius - 0.5,
            yRadius: PanelMetrics.cornerRadius - 0.5
        )
        path.lineWidth = 1
        (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.1)).setStroke()
        path.stroke()
    }

    // Purely decorative: clicks go to the content underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}
