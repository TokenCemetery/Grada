import Foundation
import GradaDomain

nonisolated extension JournalSuggestion {
    /// Why, e.g. "Resting HR high, breathing fast".
    var reason: String {
        switch basis {
        case let .vitalsOff(kinds):
            return kinds.map(\.offText).joined(separator: ", ").capitalizedFirst
        case let .daytimeSleep(asleep):
            return String(localized: "\(DurationText.hoursMinutes(asleep)) of daytime sleep")
        case let .mindfulSessions(time):
            return String(localized: "\(DurationText.hoursMinutes(time)) of mindful sessions")
        case let .daylight(time):
            return String(localized: "\(DurationText.hoursMinutes(time)) in daylight")
        case let .drinksLogged(count):
            let amount = JournalTag.Amount.Unit.drinks
            return String(localized: "\(amount.formatted(count)) logged in Apple Health")
        case let .caffeineLogged(milligrams, cups):
            let amount = JournalTag.Amount.Unit.cups, caffeinePerCup = Self.caffeinePerCup
            return String(localized: "\(Int(milligrams.rounded())) mg of caffeine, about \(amount.formatted(cups)) of coffee at \(Int(caffeinePerCup)) mg each (USDA)",
                          comment: "e.g. 190 mg of caffeine, about 2 cups of coffee at 95 mg each (USDA)")
        }
    }
}

private nonisolated extension JournalSuggestion.Vital.Kind {
    /// How it's off when it points to illness.
    var offText: String {
        switch self {
        case .hrv: String(localized: "HRV low", comment: "Part of a list of vitals outside the normal range")
        case .restingHeartRate: String(localized: "resting HR high", comment: "Part of a list of vitals outside the normal range")
        case .breathing: String(localized: "breathing fast", comment: "Part of a list of vitals outside the normal range")
        case .temperature: String(localized: "temperature up", comment: "Part of a list of vitals outside the normal range")
        }
    }
}

private nonisolated extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
