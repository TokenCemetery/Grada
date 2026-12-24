import Foundation
import GradaDomain

nonisolated extension Recovery {
    /// "2 more factors": inputs off besides the one named, with each language's plural (#287). Recovery's detail
    /// screen lists them all.
    static func moreFactors(_ count: Int) -> String {
        String(localized: "\(count) more factors", bundle: .module, comment: "Recovery or Training Readiness: inputs off besides the one named, e.g. Short sleep · 2 more factors")
    }
}

nonisolated extension Recovery.Result {
    /// The first input that's off, e.g. "HRV below baseline", or "Close to your normal".
    var reason: String {
        switch off.count {
        case 0: String(localized: "Close to your normal", bundle: .module)
        case 1: off[0].reason
        // Says what the count is, so it doesn't read as a change to the score (#287).
        default: String(localized: "\(off[0].reason) · \(Recovery.moreFactors(off.count - 1))", bundle: .module)
        }
    }
}

nonisolated extension Recovery.Check {
    public var reason: String { kind.reason }

    public var name: String {
        switch kind {
        case .hrv: String(localized: "HRV", bundle: .module)
        case .restingHeartRate: String(localized: "Resting HR", bundle: .module)
        case .sleep: String(localized: "Sleep", bundle: .module)
        case .breathing: String(localized: "Breathing", bundle: .module)
        }
    }
}

nonisolated extension Recovery.Check.Kind {
    /// How it's described when off, e.g. "HRV below baseline". "Baseline", not "normal": Health Status's normal range
    /// is wider and two-sided, so a reading can be in range there and still off here (#278).
    var reason: String {
        switch self {
        case .hrv: String(localized: "HRV below baseline", bundle: .module)
        case .restingHeartRate: String(localized: "Resting HR above baseline", bundle: .module)
        case .sleep: String(localized: "Short sleep", bundle: .module)
        case .breathing: String(localized: "Breathing rate up", bundle: .module)
        }
    }
}
