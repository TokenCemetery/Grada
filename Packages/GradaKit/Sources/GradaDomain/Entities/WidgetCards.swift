import Foundation

/// One card as the widgets show it, already formatted and colored by the app, so a widget only draws it.
public nonisolated struct WidgetCard: Codable, Hashable, Identifiable, Sendable {
    /// The `CardKind` raw value.
    public let id: String
    public let title: String
    public let symbol: String
    public let tint: CardTint
    public let period: String
    /// Nil means there's no data for this card.
    public var value: String?
    public let unit: String
    public let comparison: String?
    public let comparisonWarns: Bool
    public let style: CardValueStyle
    /// Optional so an existing widget cache can still be decoded.
    public var isGoalLearning: Bool? = nil
    /// Resources only: 0–100, drawn as a battery. Nil without a level, which mustn't look like an empty one. Optional
    /// for the same reason.
    public var level: Double? = nil

    public init(id: String, title: String, symbol: String, tint: CardTint, period: String, value: String? = nil,
                unit: String, comparison: String?, comparisonWarns: Bool, style: CardValueStyle,
                isGoalLearning: Bool? = nil, level: Double? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.period = period
        self.value = value
        self.unit = unit
        self.comparison = comparison
        self.comparisonWarns = comparisonWarns
        self.style = style
        self.isGoalLearning = isGoalLearning
        self.level = level
    }
}

/// The cards the app last wrote for the widgets. Stays in the App Group container on this device: no iCloud,
/// no backup, no network (#129).
public nonisolated struct WidgetCards: Codable, Sendable {
    static let appGroup = "group.com.GitHub.TokenCemetery.Grada"
    /// The widget's kind in WidgetKit.
    public static let widgetKind = "GradaCard"
    /// The card a new widget shows.
    public static let defaultCardID = "recovery"

    /// When the cards were built.
    var date: Date
    public var colorBlind: Bool
    public var cards: [WidgetCard]

    public init(date: Date, colorBlind: Bool, cards: [WidgetCard]) {
        self.date = date
        self.colorBlind = colorBlind
        self.cards = cards
    }

    /// The card as it should read on `day`. Values built on an earlier day are dropped, since their
    /// "Today" no longer holds; the app writes fresh ones on its next import.
    public func card(_ id: String, on day: Date, calendar: Calendar = .current) -> WidgetCard? {
        guard var card = cards.first(where: { $0.id == id }) else { return nil }
        if !calendar.isDate(date, inSameDayAs: day) {
            card.value = nil
            card.level = nil
        }
        return card
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "WidgetCards.json")
    }

    /// Nil before the app has written any cards.
    public static func load() -> WidgetCards? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetCards.self, from: data)
    }

    public func save() throws {
        guard var url = Self.url else { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Health data stays out of device backups too (#339). Set each time, as an atomic write makes a new file.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
