import Foundation
import GradaDomain

nonisolated extension RacePredictor.Distance {
    var name: String {
        switch self {
        case .fiveK: String(localized: "5K", bundle: .module, comment: "Race distance name")
        case .tenK: String(localized: "10K", bundle: .module, comment: "Race distance name")
        case .half: String(localized: "Half", bundle: .module, comment: "Race distance name, short for half marathon")
        case .marathon: String(localized: "Marathon", bundle: .module, comment: "Race distance name")
        }
    }
}

nonisolated extension RacePredictor.Trend {
    var word: String {
        switch self {
        case .improving: String(localized: "Improving", bundle: .module)
        case .steady: String(localized: "Steady", bundle: .module)
        case .declining: String(localized: "Declining", bundle: .module)
        }
    }
}
