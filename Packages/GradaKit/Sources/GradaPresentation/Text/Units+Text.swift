import Foundation
import GradaDomain

nonisolated extension Units {
    static var miles: String { String(localized: "mi", bundle: .module, comment: "Unit: miles") }

    public static func temperatureUnit(usesMetric: Bool) -> String {
        usesMetric ? "°C" : "°F"
    }
}
