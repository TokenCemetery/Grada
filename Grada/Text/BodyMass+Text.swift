import Foundation
import GradaDomain

nonisolated extension BodyMass {
    /// Kilograms, or pounds in the US.
    static func unit(usesMetric: Bool) -> String {
        usesMetric ? String(localized: "kg", comment: "Unit: kilograms") : String(localized: "lb", comment: "Unit: pounds")
    }
}

nonisolated extension BodyMass.BMIClass {
    var title: String {
        switch self {
        case .underweight: String(localized: "Underweight", comment: "WHO BMI class")
        case .normal: String(localized: "Normal", comment: "WHO BMI class")
        case .preObese: String(localized: "Pre-obese", comment: "WHO BMI class")
        case .obese: String(localized: "Obese", comment: "WHO BMI class")
        }
    }
}
