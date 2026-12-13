import CoreGraphics

/// Every fixed measurement of the history panel, in points.
enum PanelMetrics {
    static let panelWidth: CGFloat = 282
    static let maxPanelHeight: CGFloat = 633
    static let cornerRadius: CGFloat = 12
    static let headerHeight: CGFloat = 30

    static let cardSize = CGSize(width: 246, height: 110)
    static let cardSpacing: CGFloat = 10
    static let cardCornerRadius: CGFloat = 8
    /// Distance from the panel's left edge to a card. Cards are centered:
    /// the same space is left on the right, where the scroller appears.
    static var cardLeading: CGFloat { (panelWidth - cardSize.width) / 2 }

    /// Space below the last card, in addition to half a `cardSpacing`.
    static let listBottomInset: CGFloat = 5
    static let emptyStateHeight: CGFloat = 120

    /// Gap between the menu bar and the top of the panel.
    static let menuBarGap: CGFloat = 5
    /// Minimum distance kept from the screen edges.
    static let screenMargin: CGFloat = 8

    /// Insets of the text inside a card. The strip below the text is kept
    /// free for the source icon and the hover controls.
    static let textInsets = (top: CGFloat(8), horizontal: CGFloat(9))
    static let textHeight: CGFloat = 68
    static let footerInset: CGFloat = 9

    /// Vertical distance from one card's top to the next.
    static func historyHeight(forItemCount count: Int, compact: Bool = false) -> CGFloat {
        // Search bar, filters, footer, and room for the first date heading.
        let rows = CGFloat(count) * ((compact ? 68 : cardSize.height) + cardSpacing)
        return max(235, min(720, headerHeight + 84 + listBottomInset + rows))
    }

    static var rowPitch: CGFloat { cardSize.height + cardSpacing }

    /// Height of the scrollable content for `count` cards.
    static func listContentHeight(forItemCount count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * rowPitch + listBottomInset
    }

    /// The panel shrinks to fit a short history and stops growing at
    /// `maxPanelHeight` (or the available screen height, if that is less).
    static func panelHeight(forItemCount count: Int, availableHeight: CGFloat = .greatestFiniteMagnitude) -> CGFloat {
        let content = count == 0 ? emptyStateHeight : listContentHeight(forItemCount: count)
        return min(headerHeight + content, maxPanelHeight, max(availableHeight, headerHeight + emptyStateHeight))
    }
}
