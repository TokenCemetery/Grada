import Foundation

/// How good a day was for one metric; drives the calendar's day colours. Shared with the widgets, which only
/// need the value colors; the calendar's colors are in `GradaUI`.
public nonisolated enum DayRating: String, CaseIterable, Codable, Sendable {
    case good, fair, poor
}

/// How a card colors its value. Home cards and widgets both draw it, so a widget matches its card.
public nonisolated enum CardValueStyle: Codable, Hashable, Sendable {
    case plain
    case rated(DayRating)
    case good
    case warning
}

/// A card category's icon color. System colors already adapt to light and dark mode.
public nonisolated enum CardTint: String, Codable, Sendable {
    case green, indigo, red, orange, teal, purple
}
