import Foundation
import GradaDomain

nonisolated extension Units {
    static var miles: String { String(localized: "mi", comment: "Unit: miles") }

    static func temperatureUnit(usesMetric: Bool) -> String {
        usesMetric ? "°C" : "°F"
    }
}
