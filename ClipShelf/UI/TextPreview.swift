import AppKit
import SwiftUI

/// Draws the start of an attributed string, clipped to the view.
///
/// Only lines that fit completely are drawn, so the text never ends in a
/// half-visible row or an ellipsis. Right-to-left paragraphs, background
/// colors and mixed fonts are laid out by TextKit exactly as in a text view,
/// without the cost of one per card.
final class TextPreviewView: NSView {
    var content: NSAttributedString? {
        didSet {
            guard content !== oldValue else { return }
            storage.setAttributedString(content ?? NSAttributedString())
            needsDisplay = true
        }
    }

    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer(size: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.lineFragmentPadding = 0
        layoutManager.usesDefaultHyphenation = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clipsToBounds = true
        // Decorative: the card itself carries the accessibility label.
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    // Clicks belong to the card underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // Semantic text colors resolve differently in light and dark mode.
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard storage.length > 0, bounds.width > 0, bounds.height > 0 else { return }

        container.size = bounds.size
        var glyphRange = layoutManager.glyphRange(for: container)

        if glyphRange.length == 0 {
            // The first line is taller than the view (a very large font).
            // Draw that one line and let the view clip it.
            container.size = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
            var firstLine = NSRange()
            _ = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &firstLine)
            glyphRange = firstLine
        }

        layoutManager.drawBackground(forGlyphRange: glyphRange, at: .zero)
        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
    }
}

/// SwiftUI wrapper for `TextPreviewView`.
struct TextPreview: NSViewRepresentable {
    let content: NSAttributedString

    func makeNSView(context: Context) -> TextPreviewView {
        let view = TextPreviewView(frame: .zero)
        view.content = content
        return view
    }

    func updateNSView(_ view: TextPreviewView, context: Context) {
        view.content = content
    }
}
