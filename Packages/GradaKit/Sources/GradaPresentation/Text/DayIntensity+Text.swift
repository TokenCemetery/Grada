import Foundation
import GradaDomain

nonisolated extension DayIntensity.Band {
    var title: String {
        switch self {
        case .veryLight: String(localized: "Very light", bundle: .module)
        case .light: String(localized: "Light", bundle: .module)
        case .moderate: String(localized: "Moderate", bundle: .module)
        case .vigorous: String(localized: "Vigorous", bundle: .module)
        }
    }
}
