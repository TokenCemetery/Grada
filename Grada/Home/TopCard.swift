import Foundation

/// The cards above Home's grid, each shown, hidden and ordered in Customize (#302). The raw value is persisted, so
/// don't rename cases.
nonisolated enum TopCard: String, CaseIterable, Identifiable {
    /// Is something off? Last night's vitals against their normal range.
    case healthStatus
    /// How is today going? One circle per metric.
    case overallStatus
    /// What shape has today taken? Nested rings with a legend (#301).
    case dayProgress

    var id: Self { self }

    var title: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.title
        case .overallStatus: String(localized: "Overall Status", comment: "Home's top card with a circle each for load, Resources and sleep")
        case .dayProgress: String(localized: "My Day", comment: "Home's top card with nested rings for load, Resources and sleep")
        }
    }

    var summary: String {
        switch self {
        case .healthStatus: String(localized: "Last night's vitals against your normal range")
        case .overallStatus: String(localized: "Load, Resources and sleep at a glance")
        case .dayProgress: String(localized: "Load, Resources and sleep as rings")
        }
    }

    var symbol: String {
        switch self {
        case .healthStatus: CardKind.healthStatus.symbol
        case .overallStatus: "gauge.medium"
        case .dayProgress: "circle.circle"
        }
    }

    /// The cards whose snapshots it draws, in order.
    var cards: [CardID] {
        let kinds: [CardKind] = switch self {
        case .healthStatus: [.healthStatus]
        case .overallStatus, .dayProgress: [.strain, .resources, .sleepScore]
        }
        return kinds.map { CardID(kind: $0, variant: $0.defaultVariant) }
    }
}

/// The order of the top cards and which of them Home shows, saved as their names with a "-" before hidden ones.
nonisolated struct TopCards: RawRepresentable, Equatable {
    /// Every top card, hidden ones too, so a card keeps its place while it's off.
    private(set) var order: [TopCard]
    private var hidden: Set<TopCard>

    static let initial = TopCards(rawValue: TopCard.healthStatus.rawValue)

    /// Names this version doesn't know are left out; cards the value doesn't name come last, hidden.
    init(rawValue: String) {
        order = []
        hidden = []
        for name in rawValue.split(separator: ",") {
            let isHidden = name.hasPrefix("-")
            guard let card = TopCard(rawValue: String(isHidden ? name.dropFirst() : name)), !order.contains(card) else { continue }
            order.append(card)
            if isHidden { hidden.insert(card) }
        }
        for card in TopCard.allCases where !order.contains(card) {
            order.append(card)
            hidden.insert(card)
        }
    }

    var rawValue: String { order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",") }

    var shown: [TopCard] { order.filter { !hidden.contains($0) } }

    mutating func toggle(_ card: TopCard) {
        if hidden.remove(card) == nil { hidden.insert(card) }
    }

    /// Takes the offsets a list's `onMove` gives: the destination counts places before the move.
    mutating func move(from source: IndexSet, to destination: Int) {
        let moved = source.map { order[$0] }
        let before = order[..<destination].filter { !moved.contains($0) }
        let after = order[destination...].filter { !moved.contains($0) }
        order = before + moved + after
    }
}
