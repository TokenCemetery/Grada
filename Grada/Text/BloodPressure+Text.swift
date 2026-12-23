import Foundation
import GradaDomain

nonisolated extension BloodPressure {
    static let unit = "mmHg"

    /// "122/78", as a cuff shows it.
    static func reading(systolic: Double, diastolic: Double) -> String {
        let whole = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        return "\(systolic.formatted(whole))/\(diastolic.formatted(whole))"
    }
}

nonisolated extension BloodPressure.Category {
    var title: String {
        switch self {
        case .normal: String(localized: "Normal", comment: "ACC/AHA blood pressure category")
        case .elevated: String(localized: "Elevated", comment: "ACC/AHA blood pressure category")
        case .stage1: String(localized: "Stage 1", comment: "ACC/AHA blood pressure category: stage 1 hypertension")
        case .stage2: String(localized: "Stage 2", comment: "ACC/AHA blood pressure category: stage 2 hypertension")
        }
    }
}
