import Foundation

/// The card above Home's grid, picked in Customize (#300). The raw value is persisted, so don't rename cases.
nonisolated enum TopCard: String, CaseIterable, Identifiable {
    /// Is something off? Last night's vitals against their normal range.
    case healthStatus
    /// How is today going? One circle per metric.
    case overallStatus

    var id: Self { self }

    var title: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.title
        case .overallStatus: String(localized: "Overall Status", comment: "Home's top card with a circle each for load, Resources, sleep and vitals")
        }
    }

    var summary: String {
        switch self {
        case .healthStatus: String(localized: "Last night's vitals against your normal range")
        case .overallStatus: String(localized: "Load, Resources, sleep and vitals at a glance")
        }
    }

    var symbol: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.symbol
        case .overallStatus: "gauge.medium"
        }
    }

    /// The cards whose snapshots it draws, in order.
    var cards: [CardID] {
        let kinds: [CardKind] = switch self {
        case .healthStatus: [.healthStatus]
        case .overallStatus: [.strain, .resources, .sleepScore, .healthStatus]
        }
        return kinds.map { CardID(kind: $0, variant: $0.defaultVariant) }
    }
}
