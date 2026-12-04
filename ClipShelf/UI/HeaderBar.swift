import AppKit

/// The strip at the top of the panel: search field, Favorites toggle and the
/// menu button.
///
/// This part is plain AppKit because the panel moves keyboard focus in and
/// out of the search field itself (typing anywhere starts a search, ⌘F
/// focuses it, the arrow keys leave it), which needs the real text field.
@MainActor
final class HeaderBar: NSView, NSTextFieldDelegate {
    /// The search text changed, by typing or programmatically.
    var onSearchChange: ((String) -> Void)?
    /// The star button was pressed.
    var onToggleFavorites: (() -> Void)?
    /// The gear button was pressed.
    var onMenu: (() -> Void)?

    let searchField = SearchTextField()
    let favoritesButton = HeaderButton(symbolName: "star.fill")
    let menuButton = HeaderButton(symbolName: "gearshape.fill")
    /// Empties the search field. Shown only while there is text in it.
    let clearButton = NSButton()
    private let searchIcon = NSImageView()
    private let searchPill = SearchPill()

    /// Whether the panel is showing Favorites; the star is drawn stronger.
    var isShowingFavorites = false {
        didSet { updateFavoritesButton() }
    }

    /// "Increase contrast" is on in System Settings: the dimmed star and the
    /// magnifier are drawn clearly.
    var increasedContrast = false {
        didSet {
            searchPill.increasedContrast = increasedContrast
            updateFavoritesButton()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureViews()
        updateFavoritesButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func configureViews() {
        let symbol = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbol)
        searchIcon.imageScaling = .scaleNone
        searchIcon.setAccessibilityElement(false)

        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 13)
        searchField.textColor = .labelColor
        searchField.placeholderString = "Search"
        searchField.usesSingleLineMode = true
        searchField.lineBreakMode = .byTruncatingTail
        searchField.cell?.isScrollable = true
        searchField.cell?.wraps = false
        searchField.delegate = self
        searchField.setAccessibilityRole(.textField)
        searchField.setAccessibilitySubrole(.searchField)
        searchField.setAccessibilityLabel("Search clipboard history")
        searchField.onFocusChange = { [weak self] isFocused in
            self?.searchPill.isFocused = isFocused
        }

        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        clearButton.imagePosition = .imageOnly
        clearButton.imageScaling = .scaleNone
        clearButton.isBordered = false
        clearButton.setButtonType(.momentaryChange)
        // A click must not take the insertion point out of the field.
        clearButton.refusesFirstResponder = true
        clearButton.target = self
        clearButton.action = #selector(clearPressed)
        clearButton.toolTip = "Clear Search"
        clearButton.setAccessibilityLabel("Clear Search")
        clearButton.isHidden = true

        favoritesButton.target = self
        favoritesButton.action = #selector(favoritesPressed)
        menuButton.target = self
        menuButton.action = #selector(menuPressed)
        menuButton.toolTip = "Menu"
        menuButton.setAccessibilityLabel("Menu")
        menuButton.setAccessibilityHelp("Clear History, Preferences and Quit")

        for view in [searchPill, searchIcon, searchField, clearButton, favoritesButton, menuButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            // The field lines up with the cards below it.
            searchPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelMetrics.cardLeading),
            searchPill.trailingAnchor.constraint(equalTo: favoritesButton.leadingAnchor, constant: -6),
            searchPill.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchPill.heightAnchor.constraint(equalToConstant: SearchPill.height),

            searchIcon.leadingAnchor.constraint(equalTo: searchPill.leadingAnchor, constant: 6),
            searchIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: 14),

            searchField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 3),
            searchField.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -2),

            clearButton.trailingAnchor.constraint(equalTo: searchPill.trailingAnchor, constant: -4),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),

            favoritesButton.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -1),
            favoritesButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            favoritesButton.widthAnchor.constraint(equalToConstant: HeaderButton.side),
            favoritesButton.heightAnchor.constraint(equalToConstant: HeaderButton.side),

            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.menuButtonTrailing),
            menuButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: HeaderButton.side),
            menuButton.heightAnchor.constraint(equalToConstant: HeaderButton.side),
        ])
    }

    /// Distance from the panel's right edge to the gear button. The button
    /// is a little wider than its glyph, which ends where the cards end.
    static let menuButtonTrailing: CGFloat = PanelMetrics.cardLeading - 3

    // MARK: Search text

    var searchText: String {
        searchField.stringValue
    }

    /// Replaces the search text. Reports the change like typing does.
    func setSearchText(_ text: String) {
        guard text != searchField.stringValue else { return }
        searchField.stringValue = text
        clearButton.isHidden = text.isEmpty
        onSearchChange?(text)
    }

    func controlTextDidChange(_ notification: Notification) {
        clearButton.isHidden = searchField.stringValue.isEmpty
        onSearchChange?(searchField.stringValue)
    }

    @objc private func clearPressed() {
        setSearchText("")
    }

    /// Clears what only lasts while the pointer is over the header, for when
    /// the panel closes.
    func resetTransientState() {
        favoritesButton.resetHover()
        menuButton.resetHover()
    }

    // MARK: Focus

    /// Whether the insertion point is in the search field.
    var isSearchFocused: Bool {
        searchField.currentEditor() != nil
    }

    /// Moves keyboard focus into the search field.
    ///
    /// - Parameter selectAll: `true` selects the existing text, so typing
    ///   replaces it; `false` puts the insertion point at the end, so typing
    ///   continues it.
    func focusSearch(selectAll: Bool) {
        guard let window else { return }
        if !isSearchFocused {
            window.makeFirstResponder(searchField)
        }
        guard let editor = searchField.currentEditor() else { return }
        let length = (searchField.stringValue as NSString).length
        editor.selectedRange = selectAll ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
    }

    /// Whether part of the search text is selected.
    var hasSelectedSearchText: Bool {
        (searchField.currentEditor()?.selectedRange.length ?? 0) > 0
    }

    /// Whether an input method is in the middle of composing a character.
    var isComposingText: Bool {
        (searchField.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
    }

    enum EditCommand {
        case selectAll, cut, copy, undo, redo
    }

    /// Carries out a standard editing command in the search field. The app
    /// has no Edit menu to provide these shortcuts. Returns `false` if the
    /// field is not being edited.
    func performEditCommand(_ command: EditCommand) -> Bool {
        guard let editor = searchField.currentEditor() else { return false }
        switch command {
        case .selectAll: editor.selectAll(nil)
        case .cut: editor.cut(nil)
        case .copy: editor.copy(nil)
        case .undo: editor.undoManager?.undo()
        case .redo: editor.undoManager?.redo()
        }
        return true
    }

    // MARK: Buttons

    private func updateFavoritesButton() {
        let onAlpha: CGFloat = increasedContrast ? 1 : 0.8
        let offAlpha: CGFloat = increasedContrast ? 0.6 : 0.25
        // While Favorites is showing, the star is gold on a gold wash.
        favoritesButton.contentTintColor = isShowingFavorites
            ? FavoriteTint.dynamicColor(increasedContrast: increasedContrast)
            : Self.glyphColor(alpha: offAlpha)
        favoritesButton.activeBackgroundColor = isShowingFavorites
            ? FavoriteTint.dynamicColor(increasedContrast: increasedContrast, alpha: increasedContrast ? 0.3 : 0.2)
            : nil
        menuButton.contentTintColor = Self.glyphColor(alpha: onAlpha)
        searchIcon.contentTintColor = increasedContrast ? .labelColor : .secondaryLabelColor
        clearButton.contentTintColor = increasedContrast ? .labelColor : .tertiaryLabelColor

        let label = isShowingFavorites ? "Show All Items" : "Show Favorites"
        favoritesButton.toolTip = label
        favoritesButton.setAccessibilityLabel(label)
    }

    /// Black in light mode and white in dark mode, at the given strength.
    /// (`labelColor.withAlphaComponent` would freeze whichever of the two
    /// was current when it was called.)
    static func glyphColor(alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return (isDark ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
        }
    }

    @objc private func favoritesPressed() {
        onToggleFavorites?()
    }

    @objc private func menuPressed() {
        onMenu?()
    }

    /// Where the gear's menu opens: just below the button, left-aligned
    /// with it. In this view's coordinates.
    var menuOrigin: NSPoint {
        let frame = menuButton.frame
        return NSPoint(x: frame.minX, y: isFlipped ? frame.maxY + 4 : frame.minY - 4)
    }
}

/// The search field. It reports when the insertion point enters and leaves.
final class SearchTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocusChange?(true) }
        return became
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocusChange?(false)
    }
}

/// The rounded shape the search field sits in. It is outlined in the accent
/// color while the insertion point is in the field.
final class SearchPill: NSView {
    static let height: CGFloat = 22

    var isFocused = false {
        didSet { needsDisplay = true }
    }

    var increasedContrast = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 7
        HeaderBar.glyphColor(alpha: increasedContrast ? 0.1 : 0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let lineWidth: CGFloat = isFocused ? 1.5 : 1
        guard isFocused || increasedContrast else { return }
        let outline = NSBezierPath(
            roundedRect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
            xRadius: radius - lineWidth / 2,
            yRadius: radius - lineWidth / 2
        )
        outline.lineWidth = lineWidth
        (isFocused ? NSColor.controlAccentColor : HeaderBar.glyphColor(alpha: 0.6)).setStroke()
        outline.stroke()
    }
}

/// A borderless symbol button for the header. It shows a soft background
/// under the pointer and while pressed.
final class HeaderButton: NSButton {
    static let side: CGFloat = 24

    /// Drawn behind the glyph while what the button switches on is showing.
    var activeBackgroundColor: NSColor? {
        didSet { needsDisplay = true }
    }

    private var isHovered = false {
        didSet {
            if isHovered != oldValue { needsDisplay = true }
        }
    }

    private var hoverArea: NSTrackingArea?

    init(symbolName: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        // The panel moves keyboard focus here itself, on Tab, and the button
        // draws its own focus outline.
        focusRingType = .none
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        // The panel is never the active app's window, so "active always".
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    /// The pointer cannot report leaving once the panel has closed.
    func resetHover() {
        isHovered = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        if let activeBackgroundColor {
            activeBackgroundColor.setFill()
            shape.fill()
        }
        if isHighlighted || isHovered {
            HeaderBar.glyphColor(alpha: isHighlighted ? 0.14 : 0.08).setFill()
            shape.fill()
        }

        super.draw(dirtyRect)
        guard window?.firstResponder === self else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)
        outline.lineWidth = 2
        NSColor.keyboardFocusIndicatorColor.setStroke()
        outline.stroke()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
