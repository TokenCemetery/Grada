import Foundation
import GradaDomain

nonisolated extension DayIntensity.Band {
    var title: String {
        switch self {
        case .veryLight: String(localized: "Very light")
        case .light: String(localized: "Light")
        case .moderate: String(localized: "Moderate")
        case .vigorous: String(localized: "Vigorous")
        }
    }
}
