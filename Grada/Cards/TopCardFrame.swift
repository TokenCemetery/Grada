import GradaDomain
import SwiftUI

/// The title row and background Overall Status and Day Progress share.
struct TopCardFrame<Content: View>: View {
    let card: TopCard
    /// Says that a metric without a value couldn't load; the metric itself shows only a symbol.
    let loadFailed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(card.title).font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Image(systemName: card.symbol).foregroundStyle(CardCategory.status.color)
                    .accessibilityHidden(true)
            }
            content
            if loadFailed { Text.loadFailed.font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(CardView.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Stands in for a metric's value in Overall Status and Day Progress when it couldn't load.
struct LoadFailedSymbol: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
    }
}

/// How Overall Status and Day Progress name and mark their metrics.
extension CardKind {
    var statusTitle: String {
        switch self {
        case .sleepScore: String(localized: "Sleep")
        default: title
        }
    }

    var statusSymbol: String {
        switch self {
        case .strain: "figure.run"
        case .resources: "bolt.fill"
        case .sleepScore: "moon.fill"
        default: symbol
        }
    }

    /// Fixed names for UI tests, whatever the language.
    var statusIdentifier: String {
        switch self {
        case .strain: "Strain"
        case .resources: "Resources"
        default: "Sleep"
        }
    }
}
