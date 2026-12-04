import Foundation

/// Turns HTML-only items into storable card previews, one at a time, on the
/// main thread.
///
/// The system's HTML importer only works on the main thread and runs a nested
/// run loop while it parses, so conversions are queued and never overlap.
/// They happen when an item is copied, not while the list scrolls.
@MainActor
final class HTMLPreviewConverter {
    /// Called on the main thread when an item's preview has been stored.
    var onConverted: ((Int64) -> Void)?

    private let store: HistoryStore
    private var queue: [(id: Int64, html: Data)] = []
    private var isConverting = false

    init(store: HistoryStore) {
        self.store = store
    }

    func enqueue(id: Int64, html: Data) {
        // A newer copy of the same item replaces a conversion still waiting.
        queue.removeAll { $0.id == id }
        queue.append((id, html))
        scheduleNext()
    }

    private func scheduleNext() {
        // Asynchronously, so the conversion never runs inside whatever the
        // caller is in the middle of.
        DispatchQueue.main.async { [weak self] in
            self?.convertNext()
        }
    }

    private func convertNext() {
        guard !isConverting, !queue.isEmpty else { return }
        isConverting = true
        let (id, html) = queue.removeFirst()
        let preview = RichPreviewCodec.encodedPreview(fromHTML: html)
        isConverting = false

        if let preview {
            let store = self.store
            DispatchQueue.global(qos: .utility).async { [weak self] in
                do {
                    try store.setRichPreview(preview, id: id)
                } catch {
                    Log.storage.error("Could not store a preview: \(error.localizedDescription, privacy: .public)")
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    self?.onConverted?(id)
                }
            }
        }
        if !queue.isEmpty {
            scheduleNext()
        }
    }
}
