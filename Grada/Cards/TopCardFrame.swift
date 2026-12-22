import SwiftUI

/// The title row and background Overall Status and Day Progress share.
struct TopCardFrame<Content: View>: View {
    let card: TopCard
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
        }
        .padding(CardView.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// How Overall Status and Day Progress name and mark their four metrics.
extension CardKind {
    var statusTitle: String {
        switch self {
        case .strain: String(localized: "Load", comment: "Overall Status circle: today's training load as a share of an average day")
        case .sleepScore: String(localized: "Sleep")
        case .healthStatus: String(localized: "Vitals", comment: "Overall Status circle: last night's vitals against their normal range")
        default: title
        }
    }

    var statusSymbol: String {
        switch self {
        case .strain: "figure.run"
        case .resources: "bolt.fill"
        case .sleepScore: "moon.fill"
        case .healthStatus: "heart.fill"
        default: symbol
        }
    }

    /// Fixed names for UI tests, whatever the language.
    var statusIdentifier: String {
        switch self {
        case .strain: "Strain"
        case .resources: "Resources"
        case .sleepScore: "Sleep"
        default: "Vitals"
        }
    }
}
