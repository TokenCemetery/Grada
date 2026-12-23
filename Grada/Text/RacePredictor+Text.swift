import Foundation
import GradaDomain

nonisolated extension RacePredictor.Distance {
    var name: String {
        switch self {
        case .fiveK: String(localized: "5K", comment: "Race distance name")
        case .tenK: String(localized: "10K", comment: "Race distance name")
        case .half: String(localized: "Half", comment: "Race distance name, short for half marathon")
        case .marathon: String(localized: "Marathon", comment: "Race distance name")
        }
    }
}

nonisolated extension RacePredictor.Trend {
    var word: String {
        switch self {
        case .improving: String(localized: "Improving")
        case .steady: String(localized: "Steady")
        case .declining: String(localized: "Declining")
        }
    }
}
