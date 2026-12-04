import AppKit
import UniformTypeIdentifiers

/// What a copy that is neither text, a file nor a picture seems to be.
///
/// Such a copy is kept exactly as the app provided it and goes back on the
/// clipboard unchanged. The flavor only decides how its card is labelled.
enum DataFlavor: String, CaseIterable {
    case pdf
    case contact
    case calendarEvent
    case audio
    case video
    case color
    /// Something only the app it came from understands: a shape, a layer, a
    /// track, a table.
    case other

    var title: String {
        switch self {
        case .pdf: return "PDF document"
        case .contact: return "Contact"
        case .calendarEvent: return "Calendar event"
        case .audio: return "Audio"
        case .video: return "Video"
        case .color: return "Color"
        case .other: return "App data"
        }
    }

    var symbolName: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .contact: return "person.crop.rectangle"
        case .calendarEvent: return "calendar"
        case .audio: return "waveform"
        case .video: return "film"
        case .color: return "paintpalette"
        case .other: return "shippingbox"
        }
    }

    /// The flavor whose title is `title`; `.other` for anything else.
    init(title: String) {
        self = Self.allCases.first { $0.title == title } ?? .other
    }

    /// The best description of content offered in the given pasteboard types.
    static func flavor(ofTypes types: [String]) -> DataFlavor {
        let known = types.compactMap(flavor(ofType:))
        // In this order, so a drawing offered both natively and as a PDF is
        // called a PDF, which is what most apps will take from it.
        return allCases.first(where: known.contains) ?? .other
    }

    private static func flavor(ofType identifier: String) -> DataFlavor? {
        if identifier == NSPasteboard.PasteboardType.color.rawValue { return .color }
        guard let type = UTType(identifier) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .vCard) || type.conforms(to: .contact) { return .contact }
        if type.conforms(to: .calendarEvent) { return .calendarEvent }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        return nil
    }

    /// The title on the card. Data that only its own app understands is named
    /// after that app: "Keynote data".
    func cardTitle(sourceAppName: String?) -> String {
        guard self == .other, let app = sourceAppName, !app.isEmpty else { return title }
        return "\(app) data"
    }
}
