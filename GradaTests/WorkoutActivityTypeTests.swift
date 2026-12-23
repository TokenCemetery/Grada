import HealthKit
import Testing
@testable import Grada
@testable import GradaDomain

struct WorkoutActivityTypeTests {
    /// Raw values are stored as HealthKit's, so a workout must read back as the same type (#314).
    @Test(arguments: WorkoutActivityType.allCases)
    func rawValuesMatchHealthKit(type: WorkoutActivityType) {
        let apple: HKWorkoutActivityType = switch type {
        case .cycling: .cycling
        case .elliptical: .elliptical
        case .functionalStrengthTraining: .functionalStrengthTraining
        case .hiking: .hiking
        case .rowing: .rowing
        case .running: .running
        case .swimming: .swimming
        case .traditionalStrengthTraining: .traditionalStrengthTraining
        case .walking: .walking
        case .yoga: .yoga
        case .crossCountrySkiing: .crossCountrySkiing
        case .downhillSkiing: .downhillSkiing
        case .highIntensityIntervalTraining: .highIntensityIntervalTraining
        case .other: .other
        }
        #expect(type.rawValue == Int(apple.rawValue))
    }

    /// Stored with every Apple Health value, so it must never change.
    @Test func appleHealthIDIsUnchanged() {
        #expect(HealthSourceID.appleHealth == "appleHealth")
    }
}
