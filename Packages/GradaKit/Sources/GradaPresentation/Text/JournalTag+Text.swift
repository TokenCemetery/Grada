import Foundation
import GradaDomain

nonisolated extension JournalTag {
    public var title: String {
        switch self {
        case .alcohol: String(localized: "Alcohol", bundle: .module)
        case .caffeine: String(localized: "Caffeine", bundle: .module)
        case .nap: String(localized: "Nap", bundle: .module, comment: "Journal tag for daytime sleep")
        case .illness: String(localized: "Illness", bundle: .module)
        case .travel: String(localized: "Travel or jet lag", bundle: .module)
        case .nightShift: String(localized: "Night shift", bundle: .module)
        case .outdoorTime: String(localized: "Outdoor time", bundle: .module)
        case .meditation: String(localized: "Meditation", bundle: .module)
        }
    }

    /// "Alcohol · 2 drinks", or the title for yes/no tags.
    public func label(amount value: Double?) -> String {
        guard let amount, let value else { return title }
        return "\(title) · \(amount.formatted(value))"
    }
}

nonisolated extension JournalTag.Group {
    public var title: String {
        switch self {
        case .lifestyle: String(localized: "Lifestyle", bundle: .module, comment: "Journal tag group")
        case .health: String(localized: "Health", bundle: .module, comment: "Journal tag group")
        case .situation: String(localized: "Situation", bundle: .module, comment: "Journal tag group")
        case .recovery: String(localized: "Recovery", bundle: .module, comment: "Journal tag group")
        }
    }
}

nonisolated extension JournalTag.Amount {
    public func formatted(_ value: Double) -> String { unit.formatted(value) }
}

nonisolated extension JournalTag.Amount.Unit {
    func formatted(_ value: Double) -> String {
        format(Int(value.rounded()))
    }

    /// Writes a whole count with its unit, so the String Catalog can pick each language's plural form.
    private var format: (Int) -> String {
        switch self {
        case .drinks: return { String(localized: "\($0) drinks", bundle: .module, comment: "Alcoholic drinks logged; 1 drinks reads 1 drink") }
        case .cups: return { String(localized: "\($0) cups", bundle: .module, comment: "Cups of coffee logged; 1 cups reads 1 cup") }
        case .minutes: return { String(localized: "\($0) min", bundle: .module, comment: "Nap length in minutes") }
        }
    }
}
