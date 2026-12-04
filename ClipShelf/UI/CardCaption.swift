import Foundation

/// The small line at the bottom of a card: where the item came from, how
/// long ago, and its size where that helps. For example "Notes · 5m",
/// "Preview · 2h · 1200 × 800" or "Keynote · 1d · 48 KB".
enum CardCaption {
    static func text(for item: ClipSummary, now: Date = Date()) -> String {
        var parts: [String] = []
        if item.isRemote {
            parts.append("Another device")
        } else if let app = item.sourceAppName, !app.isEmpty {
            parts.append(app)
        }
        parts.append(age(from: item.lastUsedAt, to: now))
        if let detail = detail(for: item) {
            parts.append(detail)
        }
        // The mark keeps the parts in this order when an app's name is in a
        // right-to-left script.
        return "\u{200E}" + parts.joined(separator: " · ")
    }

    /// How long ago, in the shortest form: "now", "5m", "3h", "2d", "4w",
    /// "7mo", "2y".
    static func age(from date: Date, to now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let days = hours / 24
        switch (minutes, hours, days) {
        case (..<1, _, _): return "now"
        case (..<60, _, _): return "\(minutes)m"
        case (_, ..<24, _): return "\(hours)h"
        case (_, _, ..<7): return "\(days)d"
        case (_, _, ..<35): return "\(days / 7)w"
        case (_, _, ..<365): return "\(max(1, days / 30))mo"
        default: return "\(days / 365)y"
        }
    }

    /// An image's size in pixels, how many files were copied together, or
    /// how much data an app's own content takes.
    static func detail(for item: ClipSummary) -> String? {
        switch item.kind {
        case .image:
            guard let width = item.imageWidth, let height = item.imageHeight else { return nil }
            return "\(width) × \(height)"
        case .file:
            let count = item.preview.split(whereSeparator: \.isNewline).count
            return count > 1 ? "\(count) files" : nil
        case .data:
            return ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
        case .text, .richText, .url, .secret:
            return nil
        }
    }
}
