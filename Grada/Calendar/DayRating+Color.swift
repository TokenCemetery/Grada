import GradaDomain
import SwiftUI

/// The calendar's day colours; a card value's are in `Shared/CardValueStyle+Color.swift`.
nonisolated extension DayRating {
    func fill(colorBlind: Bool) -> Color {
        switch (self, colorBlind) {
        case (.good, false): .green
        case (.fair, false): .yellow
        case (.poor, false): .red
        case (.good, true): .blue
        case (.fair, true): .orange
        case (.poor, true): .primary
        }
    }

    /// Text drawn on top of `fill`.
    func foreground(colorBlind: Bool) -> Color {
        switch (self, colorBlind) {
        case (.good, false), (.fair, false), (.fair, true): .black
        case (.poor, false), (.good, true): .white
        case (.poor, true): Color(.systemBackground)
        }
    }
}
