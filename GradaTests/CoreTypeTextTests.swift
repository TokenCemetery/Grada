import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

/// The English text of core types' results, which `GradaPresentation/Text` gives them (#315). The scheme sets the
/// language but not the region, so expected numbers are formatted for the active region (#184).
struct CoreTypeTextTests {
    @Test func dataKindsAndSourceGroups() {
        #expect(DataKind.vo2Max.title == "VO₂ Max")
        #expect(DataKind.distance.title == "Walking and Running Distance")
        #expect(SourceGroup.overnightVitals.title == "HRV and Overnight Vitals")
    }

    /// The Priority screen names everything each group's order applies to (#341).
    @Test func sourceGroupContents() {
        #expect(SourceGroup.sleep.contents == ["Sleep Stages", "Bedtime and Wake-Up Time"])
        #expect(SourceGroup.heartRate.contents == ["Heart Rate Through the Day", "Resting Heart Rate"])
        #expect(SourceGroup.workouts.contents == ["VO₂ Max", "Workouts"])
        for kind in DataKind.allCases where kind != .sleep {
            #expect(SourceGroup(kind).contents.contains(kind.title))
        }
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

    @Test func trainingLabels() {
        #expect(VO2MaxZones.Zone.allCases.map(\.word) == ["Poor", "Fair", "Good", "Excellent", "Superior"])
        #expect(RacePredictor.distances.map(\.name) == ["5K", "10K", "Half", "Marathon"])
        #expect(RacePredictor.distances.map(\.meters) == [5_000, 10_000, 21_097.5, 42_195])
        let trends: [RacePredictor.Trend] = [.improving, .steady, .declining]
        #expect(trends.map(\.word) == ["Improving", "Steady", "Declining"])
        let levels: [Strain.Level] = [.low, .optimal, .high, .veryHigh]
        #expect(levels.map(\.word) == ["Low", "Optimal", "High", "Very high"])
        let factors: [TrainingReadiness.Factor] = [.sleepScore, .recovery, .hrv(.balanced), .hrv(.unbalanced), .hrv(.low), .load, .recentSleep]
        #expect(factors.map(\.reason) == ["Poor sleep", "Still recovering", "HRV balanced", "HRV unbalanced", "HRV low",
                                          "Load rising fast", "Short sleep 3 nights"])
        #expect(TrainingPlan.Level.allCases.map(\.text) == ["Rest day", "Easy session, 30–40 minutes",
                                                            "Moderate session, 40–60 minutes", "Hard session, 45–60 minutes"])
    }

    @Test func trainingReasons() {
        let recovered = Date(timeIntervalSince1970: 1_794_787_200)
        let time = recovered.formatted(date: .omitted, time: .shortened)
        let readiness = TrainingReadiness.Result(rating: .poor, measured: 4, off: [.sleepScore, .load])
        let reasons: [(TrainingPlan.Basis, String)] = [
            (.bodyWarning(.hrvLow), Recommendation.hrvLow.reason),
            (.loadVeryHigh(ratio: 1.62), "This week's load is \(1.6.formatted())× your 4-week average, so give it a few calmer days."),
            (.lowReadiness(readiness), "Training readiness is low (Poor sleep · 1 more factor)."),
            (.recovering(until: recovered), "Still recovering from your last workout until \(time)."),
            (.loadHigh(ratio: 1.4), "This week's load is \(1.4.formatted())× your 4-week average, so hold it steady."),
            (.goalsMet, "Your week's training goals are met, so today's session is a bonus."),
            (.keepMoving, "A comfortable session keeps you moving."),
            (.workoutsBehind(done: 1, goal: 3), "1 of 3 workouts in the last 7 days."),
            (.workoutsBehind(done: 2, goal: 3), "2 of 3 workouts in the last 7 days."),
            (.intensityBehind(minutes: 99.6, goal: 150), "100 of 150 intensity minutes in the last 7 days."),
        ]
        for (basis, reason) in reasons {
            #expect(TrainingPlan.Suggestion(level: .easy, basis: basis, isPriority: false).reason == reason)
        }
        #expect(TrainingPlan.Suggestion(level: .hard, basis: .workoutsBehind(done: 0, goal: 3), isPriority: true).reason
            == "Training readiness is high. 0 of 3 workouts in the last 7 days.")
    }

    /// Each recommendation's text and reason; `RecommendationTests` has the bedtime's reasons.
    @Test func recommendations() {
        let pace = "A brisk walk is about 100 steps a minute."
        let sweetSpot = "Athletes had the fewest injuries when it stayed at \(0.8.formatted())–\(1.3.formatted())×."
        let expected: [(Recommendation, text: String, reason: String)] = [
            (.stepsGoalReached(today: 12_000, goal: 10_000, over: 2_000), "Steps goal reached",
             "\(12_000.formatted()) steps today, \(2_000.formatted()) over your goal of \(10_000.formatted())."),
            (.stepsGoalReached(today: 10_000, goal: 10_000, over: nil), "Steps goal reached", "\(10_000.formatted()) steps today, right on your goal."),
            (.stepsLeft(1_580, goal: 10_000, minutes: 16), "Walk about 16 more minutes", "\(1_580.formatted()) steps to today's goal of \(10_000.formatted()). \(pace)"),
            (.stepsLeft(50, goal: 10_000, minutes: 1), "Walk about 1 more minute", "50 steps to today's goal of \(10_000.formatted()). \(pace)"),
            (.stepsGoal(8_000), "Reach \(8_000.formatted()) steps", "Your daily goal. \(pace)"),
            (.intensityGoalReached(total: 150, target: 150), "Weekly goal reached", "150 of 150 intensity minutes in the last 7 days."),
            (.intensityMinutesLeft(58, total: 92, target: 150), "Get about 58 more intensity minutes",
             "92 of 150 intensity minutes in the last 7 days. Each brisk minute counts once, and each vigorous minute, like running, counts twice."),
            (.irregularSleep(index: 65), "Keep a regular sleep schedule",
             "Your sleep consistency of 65 is lower than in most adults. Go to bed and get up at the same times every day, weekends included."),
            (.restingHeartRateHigh(62, normal: 52...58), "Take it easy today",
             "Resting heart rate 62 bpm is above your normal 52–58. It rises with illness, stress, alcohol and too little recovery."),
            (.hrvLow, "Keep training easy",
             "Your 7-night HRV is well below your baseline. HRV-guided training switches to easy days when it drops this far."),
            (.loadHigh(ratio: 1.6), "Ease off for a few days", "This week's load is \(1.6.formatted())× your 4-week average. \(sweetSpot)"),
            (.loadHigh(ratio: 1.4), "Hold your load steady", "This week's load is \(1.4.formatted())× your 4-week average. \(sweetSpot)"),
            (.loadLow(ratio: 0.6), "Build back up gradually", "This week's load is \(0.6.formatted())× your 4-week average. \(sweetSpot)"),
            (.monotonousLoad(2.13), "Mix hard and easy days",
             "Your load has barely changed over the last 7 days (monotony \(2.1.formatted()), above 2). Athletes fell ill most often after hard weeks with too few easy days, so make some days easier and others harder."),
            (.training(.rest, reason: "Saved this morning."), "Rest day", "Saved this morning."),
        ]
        for (recommendation, text, reason) in expected {
            #expect(recommendation.text == text)
            #expect(recommendation.reason == reason)
        }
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

    @Test func journalSuggestions() {
        let reasons: [(JournalSuggestion.Basis, String)] = [
            (.vitalsOff([.restingHeartRate, .breathing]), "Resting HR high, breathing fast"),
            (.vitalsOff([.hrv, .restingHeartRate, .temperature]), "HRV low, resting HR high, temperature up"),
            (.daytimeSleep(42 * 60), "42m of daytime sleep"),
            (.mindfulSessions(10 * 60), "10m of mindful sessions"),
            (.daylight(65 * 60), "1h 05m in daylight"),
            (.drinksLogged(1), "1 drink logged in Apple Health"),
            (.drinksLogged(2), "2 drinks logged in Apple Health"),
            (.caffeineLogged(milligrams: 189.6, cups: 2), "190 mg of caffeine, about 2 cups of coffee at 95 mg each (USDA)"),
        ]
        for (basis, reason) in reasons {
            #expect(JournalSuggestion(tag: .illness, basis: basis).reason == reason)
        }
    }

    @Test func cycle() {
        let flows: [FlowDay.Flow] = [.unspecified, .light, .medium, .heavy, .none]
        #expect(flows.map(\.title) == ["Period", "Light flow", "Medium flow", "Heavy flow", "No flow"])
        let tests: [CycleSign.OvulationTest] = [.negative, .luteinizingHormoneSurge, .indeterminate, .estrogenSurge]
        #expect(tests.map(\.title) == ["Negative", "LH surge", "Indeterminate", "Estrogen surge"])
        let mucus: [CycleSign.CervicalMucus] = [.dry, .sticky, .creamy, .watery, .eggWhite]
        #expect(mucus.map(\.title) == ["Dry", "Sticky", "Creamy", "Watery", "Egg white"])
        let evidence: [Cycle.Ovulation.Evidence] = [.lhTest, .temperatureRise(basal: true), .temperatureRise(basal: false)]
        #expect(evidence.map(\.title) == ["Positive LH test", "Basal body temperature rise", "Wrist temperature rise"])
    }

    @Test func cards() {
        #expect(CardKind.strain.title == "Load" && CardKind.sleepStages.title == "Sleep" && CardKind.vo2Max.title == "VO₂ Max")
        #expect(CardKind.bloodPressure.missingDataHint
            == "Measure with a blood pressure cuff that saves to Apple Health, or add a reading in the Health app.")
        #expect(CardKind.steps.missingDataHint == "Recorded by your iPhone or watch.")
        #expect(CardCategory.allCases.map(\.title)
            == ["Status", "Sleep", "Heart and vitals", "Activity", "Training", "Body", "History"])
        #expect(CardCategory.heart.addTitle == "Add heart and vitals")
        #expect(CardVariant.allCases.map(\.title) == ["Current", "7 days", "28 days"])
        #expect(CardPersona.allCases.map(\.title) == ["Health", "Recovery", "Training"])
        #expect(CardPersona.training.summary == "Training load, readiness and fitness")
        #expect(TopCard.allCases.map(\.title) == ["Health Status", "Overall Status", "My Day"])
        #expect(TopCard.dayProgress.summary == "Load, Resources and sleep as rings")
    }

    @Test func calendar() {
        #expect(DayRating.allCases.map(\.title) == ["Good", "Fair", "Poor"])
        #expect(CalendarMetric.allCases.map(\.title) == ["Health", "Recovery", "Activity", "Workouts", "Cycle"])
    }

    @Test func workoutTypes() {
        #expect(WorkoutActivityType.running.name == "Run" && WorkoutActivityType.running.symbol == "figure.run")
        #expect(WorkoutActivityType.functionalStrengthTraining.name == "Strength")
        #expect(WorkoutActivityType.crossCountrySkiing.name == "Ski")
    }

    /// Every type's symbol, saved without its type, reads back as a type with the same name and symbol.
    @Test(arguments: WorkoutActivityType.allCases)
    func savedSymbolsKeepTheirName(type: WorkoutActivityType) throws {
        let saved = WorkoutNames.type(rawType: try #require(WorkoutNames.rawType(symbol: type.symbol)))
        #expect(saved.name == type.name && saved.symbol == type.symbol)
    }

    @Test func workoutNames() {
        func name(_ storedName: String?, type: Int?) -> String {
            WorkoutSummary(id: "w", start: .now, duration: 60, storedName: storedName, symbol: "figure.kite",
                           energyKcal: nil, averageHeartRate: nil, activityType: type).name
        }
        #expect(name("Бег", type: 37) == "Run" && name(nil, type: 37) == "Run", "The type names it, not the stored name")
        #expect(name("Workout", type: 99_999) == "Workout")
        #expect(name("Kitesurf", type: nil) == "Kitesurf")
        #expect(name(nil, type: nil) == "Workout")
    }

    @Test func garminErrors() {
        let failures: [(GarminClient.Failure, String)] = [
            (.noKey, "No Garmin key is saved."),
            (.keyRejected, "Garmin didn't accept the key. It may have expired or been deleted."),
            (.rateLimited, "Garmin asked Grada to slow down. Grada will try again later."),
            (.http(500), "Garmin answered with HTTP 500."),
            (.notGarminToken, "Garmin's answer didn't contain a token."),
        ]
        for (failure, text) in failures {
            #expect(GarminSyncError(request: .sleep, cause: .init(failure)).text == "Sleep: \(text)")
        }
        #expect(GarminSyncError.Request.allCases.map(\.title) == ["Daily summaries", "Sleep", "HRV", "Activities", "Heart rate"])

        let topLevel = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not JSON."))
        #expect(GarminSyncError.Cause(topLevel).text == "unexpected data at top level: Not JSON.")
        let offline = URLError(.notConnectedToInternet)
        #expect(GarminSyncError.Cause(offline).text == offline.localizedDescription)
        #expect(GarminSyncError.Cause(offline).logDescription == "NSURLErrorDomain -1009")
        #expect(GarminSyncError.Cause(GarminClient.Failure.http(500)).logDescription == "http(500)")
    }

    @Test func fitImportFailures() {
        let reasons: [(FITImport.Reason, String)] = [
            (.zipped, "Unzip it in the Files app first."),
            (.undecodable(.notFIT), "Not a FIT file."),
            (.undecodable(.truncated), "The file is incomplete."),
            (.undecodable(.badChecksum), "The file is damaged."),
            (.undecodable(.undefinedMessage), "The file is damaged."),
            (.unreadable("No permission."), "No permission."),
        ]
        for (reason, text) in reasons { #expect(reason.text == text) }
    }

    @Test func sourceNames() {
        #expect(HealthSourceName.fitFiles.text == "FIT Files")
        #expect(HealthSourceName.named("Apple Health").text == "Apple Health")
    }
}
