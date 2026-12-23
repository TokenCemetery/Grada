import Foundation
import Testing
@testable import Grada

/// The English text of core types' results, which `Grada/Text` gives them (#315).
struct CoreTypeTextTests {
    @Test func dataKindsAndSourceGroups() {
        #expect(DataKind.vo2Max.title == "VO₂ Max")
        #expect(DataKind.distance.title == "Walking and Running Distance")
        #expect(SourceGroup.overnightVitals.title == "HRV and Overnight Vitals")
    }

    @Test func units() {
        #expect(Units.miles == "mi")
        #expect(Units.temperatureUnit(usesMetric: true) == "°C" && Units.temperatureUnit(usesMetric: false) == "°F")
        #expect(Mobility.speedUnit(usesMetric: true) == "km/h" && Mobility.speedUnit(usesMetric: false) == "mph")
    }

    @Test func healthClasses() {
        #expect(BodyMass.BMIClass.allCases.map(\.title) == ["Underweight", "Normal", "Pre-obese", "Obese"])
        #expect(BloodPressure.Category.allCases.map(\.title) == ["Normal", "Elevated", "Stage 1", "Stage 2"])
        let steadiness: [Mobility.Steadiness] = [.ok, .low, .veryLow]
        #expect(steadiness.map(\.title) == ["OK", "Low", "Very Low"])
    }

    @Test func scoreLabels() {
        let kinds: [Recovery.Check.Kind] = [.hrv, .restingHeartRate, .sleep, .breathing]
        #expect(kinds.map { Recovery.Check(kind: $0, value: 1, limit: 1, higherIsBetter: true).name }
            == ["HRV", "Resting HR", "Sleep", "Breathing"])
        let impacts: [HealthAge.Impact.Kind] = [.vo2Max, .restingHeartRate, .steps, .sleep, .exercise]
        #expect(impacts.map { HealthAge.Impact(kind: $0, years: 0).name } == ["VO₂ Max", "Resting HR", "Steps", "Sleep", "Exercise"])
        #expect(Resources.Cause.allCases.map(\.title)
            == ["Sleep", "Calm rest", "Being awake", "Raised heart rate", "Workouts"])
        let hrvStates: [HRVStatus.State] = [.balanced, .unbalanced, .low]
        #expect(hrvStates.map(\.word) == ["Balanced", "Unbalanced", "Low"])
        #expect(DayIntensity.Band.allCases.map(\.title) == ["Very light", "Light", "Moderate", "Vigorous"])
        #expect(IntensityZones.Zone.allCases.map(\.title) == ["Low", "Threshold", "High"])
    }

    @Test func goals() {
        #expect(GoalMetric.allCases.map(\.title)
            == ["Steps", "Floors", "Active energy", "Sleep", "Intensity minutes", "Workouts"])
        #expect(GoalMetric.steps.formatted(8_000) == 8_000.formatted())
        #expect(GoalMetric.activeEnergy.formatted(400) == "400 kcal")
        #expect(GoalMetric.sleep.formatted(7.5 * 3600) == "7h 30m")
        #expect(GoalMetric.intensityMinutes.formatted(150) == "150 min a week")
        #expect(GoalMetric.workouts.formatted(3) == "3 a week")
        #expect(GoalPreset.allCases.map(\.title) == ["Gentle", "Balanced", "Active", "Athlete"])
        #expect(GoalPreset.gentle.summary == "Getting moving or recovering")
    }

    /// Amounts read in the singular for 1 and round to whole counts.
    @Test func journalTags() {
        #expect(JournalTag.Group.allCases.map(\.title) == ["Lifestyle", "Health", "Situation", "Recovery"])
        #expect(JournalTag.alcohol.label(amount: 1) == "Alcohol · 1 drink")
        #expect(JournalTag.caffeine.label(amount: 1.6) == "Caffeine · 2 cups")
        #expect(JournalTag.nap.label(amount: 20) == "Nap · 20 min")
        #expect(JournalTag.nap.label(amount: nil) == "Nap")
        #expect(JournalTag.travel.label(amount: 2) == "Travel or jet lag", "A yes/no tag has no amount")
    }

    @Test func workoutTypes() {
        let run = WorkoutNames.info(for: .running)
        #expect(run.name == "Run" && run.symbol == "figure.run")
        #expect(WorkoutActivityType.functionalStrengthTraining.name == "Strength")
        #expect(WorkoutActivityType.crossCountrySkiing.name == "Ski")
    }

    /// Every type's symbol, saved without its type, reads back as a type with the same name and symbol.
    @Test(arguments: WorkoutActivityType.allCases)
    func savedSymbolsKeepTheirName(type: WorkoutActivityType) throws {
        let info = WorkoutNames.info(rawType: try #require(WorkoutNames.rawType(symbol: type.symbol)))
        #expect(info.name == type.name && info.symbol == type.symbol)
    }
}
