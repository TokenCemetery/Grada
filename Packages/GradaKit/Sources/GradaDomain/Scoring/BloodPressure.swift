import Foundation

/// Cuff readings' categories from the 2017 ACC/AHA guideline (Whelton et al., Hypertension 2018;71:e13): normal
/// below 120/80, elevated 120–129 with diastolic below 80, stage 1 hypertension 130–139 or 80–89, stage 2 from 140 or
/// 90. When the two numbers fall in different categories, the higher one counts. The guideline bases a diagnosis on
/// the average of several readings on several occasions, so a category here describes readings, not a diagnosis (#135).
public nonisolated enum BloodPressure {
    public enum Category: Int, CaseIterable, Comparable, Sendable {
        case normal, elevated, stage1, stage2

        public init(systolic: Double, diastolic: Double) {
            // Readings are whole millimetres of mercury; a day's average is classed as it's shown, rounded.
            let systolic = systolic.rounded(), diastolic = diastolic.rounded()
            let bySystolic: Category = switch systolic {
            case ..<120: .normal
            case ..<130: .elevated
            case ..<140: .stage1
            default: .stage2
            }
            let byDiastolic: Category = switch diastolic {
            case ..<80: .normal
            case ..<90: .stage1
            default: .stage2
            }
            self = max(bySystolic, byDiastolic)
        }

        public static func < (lhs: Category, rhs: Category) -> Bool { lhs.rawValue < rhs.rawValue }

        public var rating: DayRating {
            switch self {
            case .normal: .good
            case .elevated, .stage1: .fair
            case .stage2: .poor
            }
        }
    }

    /// Days a reading stays colored on the card; an older one is shown plain, with its date. Grada's choice.
    public static let freshDays = 7

    /// Days with both numbers, oldest first.
    public static func readings(systolic: [DayValue], diastolic: [DayValue]) -> [(day: Date, systolic: Double, diastolic: Double)] {
        let diastolicByDay = Dictionary(diastolic.compactMap { day in day.value.map { (day.day, $0) } }) { first, _ in first }
        return systolic.compactMap { day in
            guard let value = day.value, let other = diastolicByDay[day.day] else { return nil }
            return (day.day, value, other)
        }
    }
}
