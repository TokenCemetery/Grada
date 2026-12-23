import Foundation
import GradaDomain

nonisolated extension BodyMass {
    /// Kilograms, or pounds in the US.
    static func unit(usesMetric: Bool) -> String {
        usesMetric ? String(localized: "kg", bundle: .module, comment: "Unit: kilograms") : String(localized: "lb", bundle: .module, comment: "Unit: pounds")
    }
}

nonisolated extension BodyMass.BMIClass {
    var title: String {
        switch self {
        case .underweight: String(localized: "Underweight", bundle: .module, comment: "WHO BMI class")
        case .normal: String(localized: "Normal", bundle: .module, comment: "WHO BMI class")
        case .preObese: String(localized: "Pre-obese", bundle: .module, comment: "WHO BMI class")
        case .obese: String(localized: "Obese", bundle: .module, comment: "WHO BMI class")
        }
    }
}
