import Foundation
import GradaDomain

nonisolated extension JournalTag {
    var title: String {
        switch self {
        case .alcohol: String(localized: "Alcohol")
        case .caffeine: String(localized: "Caffeine")
        case .nap: String(localized: "Nap", comment: "Journal tag for daytime sleep")
        case .illness: String(localized: "Illness")
        case .travel: String(localized: "Travel or jet lag")
        case .nightShift: String(localized: "Night shift")
        case .outdoorTime: String(localized: "Outdoor time")
        case .meditation: String(localized: "Meditation")
        }
    }

    /// "Alcohol · 2 drinks", or the title for yes/no tags.
    func label(amount value: Double?) -> String {
        guard let amount, let value else { return title }
        return "\(title) · \(amount.formatted(value))"
    }
}

nonisolated extension JournalTag.Group {
    var title: String {
        switch self {
        case .lifestyle: String(localized: "Lifestyle", comment: "Journal tag group")
        case .health: String(localized: "Health", comment: "Journal tag group")
        case .situation: String(localized: "Situation", comment: "Journal tag group")
        case .recovery: String(localized: "Recovery", comment: "Journal tag group")
        }
    }
}

nonisolated extension JournalTag.Amount {
    func formatted(_ value: Double) -> String { unit.formatted(value) }
}

nonisolated extension JournalTag.Amount.Unit {
    func formatted(_ value: Double) -> String {
        format(Int(value.rounded()))
    }

    /// Writes a whole count with its unit, so the String Catalog can pick each language's plural form.
    private var format: (Int) -> String {
        switch self {
        case .drinks: return { String(localized: "\($0) drinks", comment: "Alcoholic drinks logged; 1 drinks reads 1 drink") }
        case .cups: return { String(localized: "\($0) cups", comment: "Cups of coffee logged; 1 cups reads 1 cup") }
        case .minutes: return { String(localized: "\($0) min", comment: "Nap length in minutes") }
        }
    }
}
