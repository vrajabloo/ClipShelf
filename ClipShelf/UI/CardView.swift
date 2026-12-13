import AppKit
import SwiftUI

/// The transient look of a card.
struct CardState: Equatable {
    /// Keyboard focus.
    var isSelected = false
    var isHovered = false
    /// Showing the "Copied to clipboard" confirmation.
    var isShowingCopied = false

    var isHighlighted: Bool { isSelected || isHovered }
}

/// What a card previews.
enum CardContent {
    /// Unformatted text, already styled for drawing.
    case text(NSAttributedString)
    /// Formatted text in its own fonts and colors.
    case richText(RichPreview)
    /// An image thumbnail; `nil` while it loads.
    case image(NSImage?)
    /// Content only an app understands: a symbol and a name for it.
    case data(DataFlavor, title: String)
    /// A password: its card says what it is and nothing of what it says.
    case secret
}

/// One history item in the list.
struct CardView: View {
    let item: ClipSummary
    let state: CardState
    let content: CardContent
    let appIcon: NSImage?
    /// Where the item came from and how long ago; see `CardCaption`.
    var caption = ""
    var compact = false
    var marked = false
    var shortcut: Int?
    private var cardHeight: CGFloat { compact ? 68 : PanelMetrics.cardSize.height }
    let onCopy: () -> Void
    let onCopyAsPlainText: () -> Void
    let onToggleFavorite: () -> Void
    /// Increase Contrast and Reduce Motion, as set in System Settings.
    var display = DisplayOptions()

    @Environment(\.colorScheme) private var systemColorScheme

    private static let highlightColor = Color(nsColor: .systemBlue)

    private var style: CardStyle {
        .style(increasedContrast: display.increasedContrast)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelMetrics.cardCornerRadius, style: .continuous)
        let fade = CardStyle.feedbackFadeDuration(reduceMotion: display.reduceMotion)

        ZStack {
            background
            Group {
                if compact && (item.kind == .secret || item.kind == .data) {
                    Text(item.preview).lineLimit(1).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else { preview }
            }
                .opacity(state.isShowingCopied ? 0.18 : 1)
            if isImage {
                footerScrim
                    .opacity(state.isShowingCopied ? 0.18 : 1)
            }
            if state.isHighlighted {
                Self.highlightColor.opacity(style.highlightTintOpacity)
            }
            footer
                .opacity(state.isShowingCopied ? 0.18 : 1)
            copiedBadge
                .opacity(state.isShowingCopied ? 1 : 0)
                .scaleEffect(state.isShowingCopied || fade == 0 ? 1 : 0.94)
        }
        .animation(fade > 0 ? .easeOut(duration: fade) : nil, value: state.isShowingCopied)
        .frame(width: PanelMetrics.cardSize.width, height: cardHeight)
        // A formatted card keeps its own background, so the controls drawn on
        // it follow that background rather than the system appearance.
        .environment(\.colorScheme, surfaceColorScheme)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                state.isHighlighted ? Self.highlightColor : Color.primary.opacity(style.borderOpacity),
                lineWidth: state.isHighlighted ? style.highlightBorderWidth : style.borderWidth
            )
        }
        .overlay(alignment: .topTrailing) {
            if marked || shortcut != nil {
                Text(marked ? "✓" : "⌘" + String(shortcut ?? 0))
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(marked ? Color.accentColor : Color.black.opacity(0.65), in: Capsule())
                    .foregroundStyle(.white).padding(4).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        // VoiceOver meets the card as one table cell with a description and
        // a list of actions (see `CardCellView`), not as its separate parts.
        .accessibilityHidden(true)
    }

    // MARK: Background

    @ViewBuilder
    private var background: some View {
        switch content {
        case .richText(let rich):
            Color(nsColor: rich.background ?? .white)
        case .text, .image, .data, .secret:
            systemColorScheme == .dark
                ? Color.white.opacity(style.darkBackgroundOpacity)
                : Color.white.opacity(style.lightBackgroundOpacity)
        }
    }

    private var isImage: Bool {
        if case .image = content { return true }
        return false
    }

    /// Darkens the bottom of a picture, so the caption and the star can be
    /// read whatever its colors.
    private var footerScrim: some View {
        LinearGradient(
            colors: [.black.opacity(0), .black.opacity(display.increasedContrast ? 0.75 : 0.5)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 44)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }

    /// The confirmation that appears for a moment after copying.
    private var copiedBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemGreen))
            Text("Copied to clipboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .padding(.leading, 8)
        .padding(.trailing, 11)
        .padding(.vertical, 5)
        .background(
            surfaceColorScheme == .dark ? Color(white: 0.22) : Color.white,
            in: Capsule(style: .continuous)
        )
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(style.buttonBorderOpacity), lineWidth: style.borderWidth)
        }
        .shadow(color: .black.opacity(0.14), radius: 4, y: 1)
        .allowsHitTesting(false)
    }

    /// Light or dark, according to what is actually behind the card's
    /// controls.
    private var surfaceColorScheme: ColorScheme {
        // The bottom of a picture is darkened; see `footerScrim`.
        if isImage { return .dark }
        guard case .richText(let rich) = content else { return systemColorScheme }
        let background = (rich.background ?? .white).usingColorSpace(.sRGB) ?? .white
        let luminance = 0.2126 * background.redComponent
            + 0.7152 * background.greenComponent
            + 0.0722 * background.blueComponent
        return luminance < 0.5 ? .dark : .light
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        switch content {
        case .text(let text):
            textPreview(text)
        case .richText(let rich):
            textPreview(rich.text)
        case .image(let thumbnail):
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: PanelMetrics.cardSize.width, height: cardHeight)
                    .clipped()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 24))
                    .foregroundStyle(.tertiary)
            }
        case .data(let flavor, let title):
            symbolPreview(symbol: flavor.symbolName, title: title, note: "Pastes back as it was copied")
        case .secret:
            symbolPreview(symbol: "key.fill", title: ClipKind.secretTitle, note: "Hidden")
        }
    }

    private func symbolPreview(symbol: String, title: String, note: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(display.increasedContrast ? .primary : .secondary)
                .frame(width: 38, height: 38)
                .background(
                    Color.primary.opacity(display.increasedContrast ? 0.14 : 0.07),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(display.increasedContrast ? .primary : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PanelMetrics.textInsets.horizontal + 1)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    private func textPreview(_ text: NSAttributedString) -> some View {
        TextPreview(content: text)
            .frame(
                width: PanelMetrics.cardSize.width - 2 * PanelMetrics.textInsets.horizontal - (marked || shortcut != nil ? 31 : 0),
                height: compact ? 26 : PanelMetrics.textHeight
            )
            .padding(.trailing, marked || shortcut != nil ? 31 : 0)
            .padding(.top, PanelMetrics.textInsets.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }

    // MARK: Footer

    private var footer: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 6) {
                sourceBadge
                // The button below takes this space while it is showing.
                if !showsPlainTextButton {
                    Text(caption)
                        .font(.system(size: 10.5))
                        .foregroundStyle(captionStyle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsHitTesting(false)
                }
                Spacer(minLength: 0)
                // A favorite always shows its star; other cards offer one
                // while they are highlighted.
                if item.isFavorite || state.isHighlighted {
                    favoriteButton
                }
            }
            .frame(height: 16)
            .padding(.horizontal, PanelMetrics.footerInset)
            .padding(.bottom, PanelMetrics.footerInset)

            if showsPlainTextButton {
                Button("Copy as Plain Text", action: onCopyAsPlainText)
                    .buttonStyle(CardButtonStyle(style: style))
                    .padding(.bottom, PanelMetrics.footerInset - 2)
                    .disabled(state.isShowingCopied)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var showsPlainTextButton: Bool {
        state.isHighlighted && item.hasRichText
    }

    private var captionStyle: AnyShapeStyle {
        if isImage { return AnyShapeStyle(Color.white.opacity(0.95)) }
        return display.increasedContrast ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
    }

    private var favoriteButton: some View {
        Button(action: onToggleFavorite) {
            Image(systemName: "star.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(starColor)
                // Stays visible on a photo, whatever its colors.
                .shadow(color: .black.opacity(isImage ? 0.45 : 0), radius: 1.5)
                .frame(width: 16, height: 16)
                // A larger target than the glyph.
                .padding(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-5)
        .disabled(state.isShowingCopied)
        .help(CardAction.toggleFavorite.title(for: item))
    }

    /// Gold for a favorite; a faint star is the offer to make one.
    private var starColor: Color {
        if item.isFavorite {
            return Color(nsColor: FavoriteTint.color(
                onDark: surfaceColorScheme == .dark,
                increasedContrast: display.increasedContrast
            ))
        }
        if isImage {
            return Color.white.opacity(max(0.7, style.faintStarOpacity))
        }
        return Color.primary.opacity(style.faintStarOpacity)
    }

    @ViewBuilder
    private var sourceBadge: some View {
        if item.isRemote {
            Image(systemName: "icloud.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Self.highlightColor)
                .frame(width: 16, height: 16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                }
        } else if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
        }
    }
}

/// The small bordered button that appears on a highlighted card.
struct CardButtonStyle: ButtonStyle {
    var style = CardStyle.standard
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(style == .standard ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(.primary))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(
                (colorScheme == .dark ? Color(white: 0.3) : Color.white)
                    .opacity(configuration.isPressed ? 0.6 : 1),
                in: shape
            )
            .overlay {
                shape.strokeBorder(Color.primary.opacity(style.buttonBorderOpacity), lineWidth: style.borderWidth)
            }
            .contentShape(shape)
    }
}

/// Words that describe an item to someone who cannot see its card.
enum CardDescription {
    /// For example: "Link from Safari: https://example.com", or "Favorite
    /// text from Notes: Shopping list".
    static func label(for item: ClipSummary) -> String {
        var label = kindName(for: item)
        if item.isFavorite {
            label = "Favorite " + label.prefix(1).lowercased() + label.dropFirst()
        }
        if item.isRemote {
            label += " from another device"
        } else if let app = item.sourceAppName, !app.isEmpty {
            label += " from \(app)"
        }
        let words = firstWords(of: item)
        if !words.isEmpty {
            label += ": \(words)"
        }
        return label
    }

    /// How to use the item, read after a pause.
    static let help = "Press Return to paste, or Command-C to copy. More actions are available."

    static func kindName(for item: ClipSummary) -> String {
        switch item.kind {
        case .text: return "Text"
        case .richText: return "Formatted text"
        case .url: return "Link"
        case .file: return item.preview.contains("\n") ? "Files" : "File"
        case .data: return DataFlavor(title: item.preview).title
        case .secret: return ClipKind.secretTitle
        case .image:
            if let width = item.imageWidth, let height = item.imageHeight {
                return "Image, \(width) by \(height) pixels"
            }
            return "Image"
        }
    }

    /// The beginning of the item's text on one line.
    static func firstWords(of item: ClipSummary, limit: Int = 120) -> String {
        // Its only words are its kind, which the description already gives.
        if item.kind == .data || item.kind == .secret { return "" }
        let text = item.kind == .file ? PlainTextStyler.fileNames(fromPaths: item.preview) : item.preview
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > limit ? String(words.prefix(limit)) + "…" : words
    }
}
