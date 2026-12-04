import AppKit

/// Puts a history item back on a pasteboard.
enum PasteboardWriter {
    /// Writes `payload` to `pasteboard` and returns the pasteboard's new
    /// change count, which the monitor uses to recognise the app's own write.
    ///
    /// - Parameter plainTextOnly: Drop all formatting and write just the text.
    @discardableResult
    static func write(_ payload: ClipPayload, plainTextOnly: Bool = false, to pasteboard: NSPasteboard) -> Int {
        pasteboard.clearContents()

        let item = payload.item
        let wroteOriginal: Bool
        // Only text can be reduced to plain text; anything else is written
        // as it is.
        if plainTextOnly && !item.text.isEmpty {
            wroteOriginal = false
        } else if item.kind == .image {
            wroteOriginal = writeImage(payload, to: pasteboard)
        } else {
            wroteOriginal = writeRepresentations(payload.representations, to: pasteboard)
        }

        if !wroteOriginal && !item.text.isEmpty {
            pasteboard.setString(item.text, forType: .string)
        }
        if item.kind == .secret {
            // Marked the way its password manager marked it, so that other
            // clipboard tools leave it alone.
            pasteboard.addTypes([.concealed], owner: nil)
            pasteboard.setString("", forType: .concealed)
        }
        return pasteboard.changeCount
    }

    private static func writeImage(_ payload: ClipPayload, to pasteboard: NSPasteboard) -> Bool {
        guard let data = payload.imageData, let type = payload.item.imageType else { return false }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setData(data, forType: NSPasteboard.PasteboardType(type))
        // What the app offered along with the picture, such as its own format.
        for companion in payload.representations where companion.type != type {
            pasteboardItem.setData(companion.data, forType: NSPasteboard.PasteboardType(companion.type))
        }
        return pasteboard.writeObjects([pasteboardItem])
    }

    private static func writeRepresentations(_ representations: [ClipRepresentation], to pasteboard: NSPasteboard) -> Bool {
        guard !representations.isEmpty else { return false }

        let grouped = Dictionary(grouping: representations, by: \.itemIndex)
        let pasteboardItems: [NSPasteboardItem] = grouped.keys.sorted().map { index in
            let pasteboardItem = NSPasteboardItem()
            for representation in grouped[index] ?? [] {
                pasteboardItem.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            return pasteboardItem
        }
        return pasteboard.writeObjects(pasteboardItems)
    }
}
