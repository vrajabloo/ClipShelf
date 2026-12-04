import SwiftUI

/// Why the list has nothing to show.
enum EmptyStateKind: Equatable {
    /// Nothing has been copied yet.
    case noHistory
    /// The Favorites view is open and nothing is starred.
    case noFavorites
    /// A search matched nothing.
    case noResults

    var symbolName: String {
        switch self {
        case .noHistory: return "list.clipboard"
        case .noFavorites: return "star"
        case .noResults: return "magnifyingglass"
        }
    }

    var title: String {
        switch self {
        case .noHistory: return "No clipboard history yet"
        case .noFavorites: return "No favorites yet"
        case .noResults: return "No results"
        }
    }

    var message: String {
        switch self {
        case .noHistory: return "Things you copy will appear here."
        case .noFavorites: return "Click the star on an item, or press ⌘D, to keep it here."
        case .noResults: return "Nothing matches your search."
        }
    }

    /// Which explanation fits a list that came back empty for `query`.
    static func kind(for query: HistoryQuery) -> EmptyStateKind {
        if !TextFolding.searchTokens(query.search).isEmpty { return .noResults }
        return query.favoritesOnly ? .noFavorites : .noHistory
    }
}

/// Shown instead of the list while it is empty.
struct EmptyStateView: View {
    var kind: EmptyStateKind = .noHistory
    /// "Increase contrast" is on in System Settings.
    var increasedContrast = false

    var body: some View {
        // With "Increase contrast" on, nothing is drawn in the faintest tone.
        let strong = increasedContrast
        VStack(spacing: 0) {
            Image(systemName: kind.symbolName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(strong ? .primary : .secondary)
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(strong ? 0.14 : 0.07), in: Circle())
                .accessibilityHidden(true)
            Text(kind.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 8)
            Text(kind.message)
                .font(.system(size: 11))
                .foregroundStyle(strong ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .multilineTextAlignment(.center)
        .frame(width: 210)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}
