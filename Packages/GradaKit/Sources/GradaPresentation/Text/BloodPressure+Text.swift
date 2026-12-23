import Foundation
import GradaDomain

nonisolated extension BloodPressure {
    public static let unit = "mmHg"

    /// "122/78", as a cuff shows it.
    public static func reading(systolic: Double, diastolic: Double) -> String {
        let whole = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        return "\(systolic.formatted(whole))/\(diastolic.formatted(whole))"
    }
}

nonisolated extension BloodPressure.Category {
    public var title: String {
        switch self {
        case .normal: String(localized: "Normal", bundle: .module, comment: "ACC/AHA blood pressure category")
        case .elevated: String(localized: "Elevated", bundle: .module, comment: "ACC/AHA blood pressure category")
        case .stage1: String(localized: "Stage 1", bundle: .module, comment: "ACC/AHA blood pressure category: stage 1 hypertension")
        case .stage2: String(localized: "Stage 2", bundle: .module, comment: "ACC/AHA blood pressure category: stage 2 hypertension")
        }
    }
}
