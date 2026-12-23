import Foundation
import SwiftData
import Testing
@testable import Grada

@MainActor
struct HomeLayoutTests {
    private func kinds(_ rows: [HomeRow<CardID>]) -> [HomeRow<CardKind>] {
        rows.map {
            switch $0 {
            case .cards(let cards): .cards(cards.map(\.kind))
            case .big(let card, let beside): .big(card.kind, beside: beside.map(\.kind))
            }
        }
    }

    @Test func squaresPairUpAndWideCardsFillARow() {
        let rows = HomeLayout.rows(for: [CardKind.sleepStages, .restingHeartRate, .hrv, .steps, .lastWorkout, .activeEnergy])
        #expect(rows == [.cards([.sleepStages]), .cards([.restingHeartRate, .hrv]), .cards([.steps]), .cards([.lastWorkout]), .cards([.activeEnergy])])
    }

    /// A wide card fills a row alone in 2 columns and takes two of 3 beside a square, so no row is left short.
    @Test(arguments: CardPersona.allCases, [2, 3])
    func personaFillsEveryRow(persona: CardPersona, columns: Int) {
        for row in HomeLayout.rows(for: persona.cards, columns: columns) {
            guard case .cards(let cards) = row else {
                Issue.record("\(persona) has a big card, which fills rows differently")
                continue
            }
            let squares = cards.count { $0.size == .square }
            let wides = cards.count - squares
            #expect(squares + 2 * wides == columns, "\(persona) in \(columns) columns: \(cards.map(\.kind))")
        }
    }

    /// Each summary leads with what only its own set has: steps with exercise minutes for Health, sleep consistency for
    /// Recovery, readiness and VO₂ max for Training, so the summaries stay true to the lists (#289).
    @Test func personaSummariesNameWhatSetsThemApart() {
        let distinct: [CardPersona: Set<CardKind>] = [
            .health: [.steps, .exerciseMinutes], .recovery: [.sleepConsistency], .training: [.trainingReadiness, .vo2Max],
        ]
        for (persona, kinds) in distinct {
            #expect(kinds.isSubset(of: persona.cards.map(\.kind)), "\(persona)")
            for other in CardPersona.allCases where other != persona {
                #expect(!kinds.isSubset(of: other.cards.map(\.kind)), "\(other) has \(persona)'s \(kinds)")
            }
        }
        #expect(Set(CardPersona.allCases.map(\.summary)).count == CardPersona.allCases.count)
    }

    /// The summary card on top already shows these (#303).
    @Test(arguments: CardPersona.allCases) func personaDoesNotRepeatItsTopCards(persona: CardPersona) {
        let onTop = Set(persona.topCards(hasSummaryData: true).shown.flatMap(\.cards).map(\.kind))
        #expect(onTop.isDisjoint(with: persona.cards.map(\.kind)))
        #expect(Set(persona.cards).count == persona.cards.count)
    }

    @Test func personaTopCardsPairHealthStatusWithASummary() {
        #expect(CardPersona.health.topCards(hasSummaryData: true).shown == [.dayProgress, .healthStatus])
        #expect(CardPersona.recovery.topCards(hasSummaryData: true).shown == [.healthStatus, .overallStatus])
        #expect(CardPersona.training.topCards(hasSummaryData: true).shown == [.overallStatus, .healthStatus])
        for persona in CardPersona.allCases {
            #expect(persona.topCards(hasSummaryData: false).shown == [.healthStatus], "\(persona)")
        }
    }

    @Test func healthPersonaLayout() {
        #expect(kinds(HomeLayout.rows(for: CardPersona.health.cards)) == [
            .cards([.recovery, .heartRate]), .cards([.activeEnergy, .steps]), .cards([.sleepStages]),
            .cards([.healthAge, .sleepNeed]), .cards([.lastWorkout]), .cards([.exerciseMinutes, .hrvStatus]),
        ])
    }

    @Test func threeColumnsPutAWideCardBesideTheNextSquare() {
        #expect(kinds(HomeLayout.rows(for: CardPersona.health.cards, columns: 3)) == [
            .cards([.recovery, .heartRate, .activeEnergy]), .cards([.steps, .sleepStages]),
            .cards([.healthAge, .sleepNeed, .exerciseMinutes]), .cards([.lastWorkout, .hrvStatus]),
        ])
    }

    @Test func threeColumnsPutASquareBeforeAWideCard() {
        let rows = HomeLayout.rows(for: [CardKind.hrvStatus, .recovery, .steps, .activeEnergy, .lastWorkout, .hrv], columns: 3)
        #expect(rows == [.cards([.hrvStatus, .recovery, .steps]), .cards([.activeEnergy, .lastWorkout]), .cards([.hrv])])
    }

    @Test func threeColumnsFillAShortRowWithALaterSquare() {
        let rows = HomeLayout.rows(for: [CardKind.steps, .hrv, .lastWorkout, .recovery], columns: 3)
        #expect(rows == [.cards([.steps, .hrv, .recovery]), .cards([.lastWorkout])])
    }

    @Test func threeColumnsStackTwoSquaresBesideABigCard() {
        let rows = HomeLayout.rows(for: [CardKind.last30Days, .steps, .hrv, .recovery], columns: 3)
        #expect(rows == [.big(.last30Days, beside: [.steps, .hrv]), .cards([.recovery])])
    }

    @Test func bigCardTakesTheFullWidthWithoutTwoSquares() {
        let rows = HomeLayout.rows(for: [CardKind.last30Days, .steps], columns: 3)
        #expect(rows == [.cards([.last30Days]), .cards([.steps])])
    }
}

@MainActor
struct CardVariantTests {
    private let builder = SnapshotBuilder(source: SampleDataSource())

    @Test func cardsSavedBeforeVariantsKeepTheirLook() {
        let card = HomeCard(CardID(kind: .distance), position: 0)
        card.variantRawValue = ""
        #expect(card.cardID == CardID(kind: .distance, variant: .week))
    }

    @Test func unsupportedVariantFallsBackToTheDefault() {
        let card = HomeCard(CardID(kind: .heartRate, variant: .week), position: 0)
        #expect(card.cardID == CardID(kind: .heartRate, variant: .current))
        let recovery = HomeCard(CardID(kind: .recovery, variant: .current), position: 0)
        #expect(recovery.cardID == CardID(kind: .recovery, variant: .week))
    }

    @Test func retiredCardsLeaveHomeAndTheGallery() {
        #expect(HomeCard(CardID(kind: .restingHeartRate), position: 0).cardID == nil)
        #expect(HomeCard(CardID(kind: .hrv), position: 0).cardID == nil)
        #expect(!CardID.gallery.contains { $0.kind.isRetired })
    }

    @Test func everyVariantBuildsFromSampleData() async throws {
        for card in CardID.gallery {
            let snapshot = try await builder.snapshot(for: card.kind, variant: card.variant)
            #expect(snapshot.value != nil, "\(card) has no value")
        }
    }

    @Test func totalsWithAGoal() async throws {
        var builder = builder
        builder.goals = GoalHistory([GoalEntry(metric: .steps, value: 9_000, effectiveFrom: Calendar.current.startOfDay(for: .now), reason: .edit)])
        let current = try await builder.snapshot(for: .steps, variant: .current)
        let week = try await builder.snapshot(for: .steps, variant: .week)
        guard case .progress(_, 9_000, false) = current.chart else { Issue.record("\(current.chart)"); return }
        guard case .bars(let days, 9_000, nil) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(days.count == 7)
        #expect(current.value == week.value)
    }

    @Test func totalsWithoutAGoalUseTheAverage() async throws {
        let current = try await builder.snapshot(for: .distance, variant: .current)
        let week = try await builder.snapshot(for: .distance, variant: .week)
        guard case .progress(_, _, true) = current.chart else { Issue.record("\(current.chart)"); return }
        guard case .bars(_, nil, nil) = week.chart else { Issue.record("\(week.chart)"); return }
    }

    @Test func sleepFillsTowardItsGoal() async throws {
        let week = try await builder.snapshot(for: .sleepDuration, variant: .week)
        guard case .sleep(let nights, let target?) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(nights.count == 7)
        #expect(target > 0)
    }

    @Test func wristTempShowsTheTemperatureAndTheWeek() async throws {
        #expect(CardKind.wristTemperature.defaultVariant == .week)
        var builder = builder
        builder.usesMetric = true
        let snapshot = try await builder.snapshot(for: .wristTemperature, variant: .week)
        guard case .line(let values, let range?) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(values.count == 7)
        let value = try #require(snapshot.value.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) })
        #expect((30...40).contains(value), "Shows the temperature, not the change")
        #expect((30...40).contains(range.lowerBound))
        #expect(snapshot.rating != nil)

        let current = try await builder.snapshot(for: .wristTemperature, variant: .current)
        guard case .range(_, let gauge, nil, _?, 1) = current.chart else { Issue.record("\(current.chart)"); return }
        #expect(gauge == range, "Only a rise warns, on the same range as the week")
    }

    @Test func vitalsMarkTheRange() async throws {
        for kind in [CardKind.oxygenSaturation, .respiratoryRate] {
            let snapshot = try await builder.snapshot(for: kind)
            guard case .range(_, _, let below, let above, _) = snapshot.chart else { Issue.record("\(kind): \(snapshot.chart)"); continue }
            if kind == .oxygenSaturation {
                #expect(below != nil && above == nil, "Only low blood oxygen warns")
            } else {
                #expect(below == nil && above != nil, "Only a high respiratory rate warns")
            }
            #expect(snapshot.rating != nil)
        }
    }

    @Test func hrvCurrentWarnsOnBothSides() async throws {
        #expect(CardKind.hrvStatus.defaultVariant == .week)
        let snapshot = try await builder.snapshot(for: .hrvStatus, variant: .current)
        guard case .range(_, let baseline, let below?, let above?, 0) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(below == (baseline.upperBound - baseline.lowerBound) / 2, "Red from twice the half-width under the mean")
        #expect(above == .infinity, "Above the baseline stays yellow")
    }

    @Test func heartRateDrawsTodaysCurve() async throws {
        let snapshot = try await builder.snapshot(for: .heartRate)
        guard case .intraday(let points, _) = snapshot.chart, !points.isEmpty else { Issue.record("\(snapshot.chart)"); return }
        #expect(snapshot.rating != nil, "Rated by today's resting heart rate")
        #expect(snapshot.comparison?.contains("Resting") == true)
    }

    @Test func recoveryColorsEachDay() async throws {
        let week = try await builder.snapshot(for: .recovery, variant: .week)
        guard case .bars(let shares, 1, let ratings?) = week.chart else { Issue.record("\(week.chart)"); return }
        #expect(ratings.count == shares.count)
        #expect(shares.allSatisfy { ($0 ?? 0) <= 1 }, "Each bar is the share of inputs in range")
        #expect(week.rating.map(\.title) == week.value)
    }

    @Test func scoresAreRated() async throws {
        for kind in [CardKind.resources, .hrvStatus, .vo2Max] {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.rating != nil, "\(kind) has no rating")
        }
    }
}

struct RatingTests {
    @Test func resourcesBands() {
        #expect([Resources.rating(80), Resources.rating(50), Resources.rating(20)] == [.good, .fair, .poor])
        #expect([Resources.rating(67), Resources.rating(66), Resources.rating(34), Resources.rating(33)] == [.good, .fair, .fair, .poor])
    }

    @Test func wristTempOnlyFlagsARise() {
        let normal = 35.2...36.0
        #expect(DayRatings.range(34.6, normal: normal, higherIsBetter: false) == .good)
        #expect(DayRatings.range(35.6, normal: normal, higherIsBetter: false) == .good)
        #expect(DayRatings.range(36.1, normal: normal, higherIsBetter: false) == .fair)
        #expect(DayRatings.range(36.4, normal: normal, higherIsBetter: false) == .poor)
    }

    @Test func activityDaysRateStepsAgainstThatDaysGoal() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = { calendar.date(byAdding: .day, value: $0, to: today)! }
        let goals = GoalHistory([GoalEntry(metric: .steps, value: 6_000, effectiveFrom: day(-2), reason: .edit)])
        let series = [DayValue(day: day(-4), value: 9_000), DayValue(day: day(-3), value: nil),
                      DayValue(day: day(-2), value: 6_000), DayValue(day: day(-1), value: 4_000),
                      DayValue(day: today, value: 3_000)]
        let ratings = DayRatings.rateActivity(steps: series, activeEnergy: [], goals: goals, today: today)
        #expect(ratings[day(-4)] == .good, "Before the first goal, that goal")
        let unset = DayRatings.rateActivity(steps: [DayValue(day: day(-4), value: 9_000)], activeEnergy: [], goals: GoalHistory(), today: today)
        #expect(unset[day(-4)] == .fair, "Without any goal, 10,000 steps")
        #expect(ratings[day(-3)] == nil, "No steps, no rating")
        #expect(ratings[day(-2)] == .good)
        #expect(ratings[day(-1)] == .poor)
        #expect(ratings[today] == nil, "Today isn't over")
        let reached = DayRatings.rateActivity(steps: [DayValue(day: today, value: 6_500)], activeEnergy: [], goals: goals, today: today)
        #expect(reached[today] == .good)
    }

    @Test func calendarKeepsLearningDaysFreeOfMissesAfterCalibration() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = calendar.dayStarts(5, endingOn: today)
        let history = GoalHistory([
            GoalEntry(metric: .steps, value: 7_500, effectiveFrom: days[0], reason: .learning),
            GoalEntry(metric: .steps, value: 5_000, effectiveFrom: days[3], reason: .calibrated),
        ])
        let values = zip(days, [0.0, 6_000, 7_500, 3_000, 4_000]).map { DayValue(day: $0, value: $1) }
        let ratings = DayRatings.rateActivity(steps: values, activeEnergy: [], goals: history, today: today)
        #expect(ratings == [days[2]: .good, days[3]: .poor])
    }

    /// A ride adds few steps, so a day takes the better of steps and active energy (#306).
    @Test func activityDaysTakeTheBetterOfStepsAndEnergy() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        func rating(_ steps: Double?, _ energy: Double?, on day: Date? = nil, stepsReason: GoalEntry.Reason = .calibrated,
                    energyReason: GoalEntry.Reason? = .calibrated) -> DayRating? {
            let day = day ?? yesterday
            var entries = [GoalEntry(metric: .steps, value: 10_000, effectiveFrom: yesterday, reason: stepsReason)]
            if let energyReason {
                entries.append(GoalEntry(metric: .activeEnergy, value: 400, effectiveFrom: yesterday, reason: energyReason))
            }
            return DayRatings.rateActivity(steps: [DayValue(day: day, value: steps)],
                                           activeEnergy: [DayValue(day: day, value: energy)],
                                           goals: GoalHistory(entries), today: today)[day]
        }
        #expect(rating(5_000, 400) == .good)
        #expect(rating(5_000, 300) == .fair)
        #expect(rating(5_000, 100) == .poor)
        #expect(rating(10_000, 100) == .good, "Low energy doesn't lower a day")
        #expect(rating(8_000, 100) == .fair)
        #expect(rating(5_000, nil) == .poor)
        #expect(rating(5_000, 400, energyReason: nil) == .poor, "No Active Energy goal")
        #expect(rating(nil, 400) == nil, "No steps, no rating")

        #expect(rating(5_000, 300, on: today) == nil, "Today isn't over")
        #expect(rating(5_000, 400, on: today) == .good)

        #expect(rating(5_000, 100, stepsReason: .learning) == nil, "A learning goal has no misses")
        #expect(rating(5_000, 300, stepsReason: .learning) == nil)
        #expect(rating(5_000, 400, stepsReason: .learning) == .good)
        #expect(rating(5_000, 300, energyReason: .learning) == .poor)
        #expect(rating(5_000, 400, energyReason: .learning) == .good)
    }

    @Test func vo2MaxZonesFollowFRIENDPercentiles() {
        let men = VO2MaxZones.bounds(age: 25, sex: .male)
        #expect(men == [40.1, 48.0, 55.2, 61.8])
        #expect(VO2MaxZones.zone(40.0, bounds: men) == .poor)
        #expect(VO2MaxZones.zone(48.0, bounds: men) == .good)
        #expect(VO2MaxZones.zone(65, bounds: men) == .superior)
        #expect(VO2MaxZones.bounds(age: 18, sex: .female) == VO2MaxZones.bounds(age: 25, sex: .female))
        #expect(VO2MaxZones.bounds(age: 85, sex: .male) == VO2MaxZones.bounds(age: 75, sex: .male))
    }

    @Test func raceTrendIgnoresSmallChanges() {
        #expect(RacePredictor.trend(from: 48, to: 48.4) == "Steady")
        #expect(RacePredictor.trend(from: 48, to: 48.6) == "Improving")
        #expect(RacePredictor.trend(from: 48, to: 47.4) == "Declining")
    }
}

@MainActor
struct BaselineTests {
    @Test func calibratingUntilSevenDays() {
        #expect(Baseline.normalRange(history: [50, 52, 51, 49, 50, 51], minimumHalfWidth: 1) == nil)
    }

    @Test func rangeIsMeanPlusMinusTwoStandardDeviations() throws {
        let range = try #require(Baseline.normalRange(history: [48, 50, 52, 48, 50, 52, 50], minimumHalfWidth: 0))
        // Mean 50, sample SD ≈ 1.633.
        #expect(abs(range.lowerBound - 46.73) < 0.01)
        #expect(abs(range.upperBound - 53.27) < 0.01)
    }

    @Test func rangeNeverNarrowerThanMinimum() throws {
        let range = try #require(Baseline.normalRange(history: Array(repeating: 54, count: 10), minimumHalfWidth: 3))
        #expect(range == 51...57)
    }
}

@MainActor
struct SnapshotBuilderTests {
    @Test func durationFormatting() {
        #expect(DurationText.hoursMinutes(7 * 3600 + 42 * 60) == "7h 42m")
        #expect(DurationText.hoursMinutes(45 * 60) == "45m")
        #expect(SnapshotBuilder.signedMinutes(18 * 60) == "+18m")
        #expect(SnapshotBuilder.signedMinutes(-75 * 60) == "−1h 15m")
    }

    @Test func everyCardBuildsFromSampleData() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        for kind in CardKind.allCases {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.value != nil, "\(kind) has no value")
        }
    }

    @Test func hrvStatusShowsAStatusWithEnoughHistory() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .hrvStatus)
        #expect(snapshot.value != "Calibrating")
        let comparison = try #require(snapshot.comparison)
        #expect(["Balanced", "Unbalanced", "Low"].contains { comparison.hasPrefix($0) }, "\(comparison)")
    }
}

@MainActor
struct HealthImporterTests {
    private let calendar = Calendar.current
    private let container: ModelContainer
    private let context: ModelContext
    private let importer: HealthImporter

    init() throws {
        container = try ModelContainer(
            for: HomeCard.self, DaySummary.self, WorkoutRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        importer = HealthImporter(sources: [], fitFiles: FITFileSource(timelineURL: timeline), container: container)
    }

    private var today: Date { calendar.startOfDay(for: .now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    private func batch(steps: [Double?], workouts: [WorkoutSummary] = []) -> HealthBatch {
        let days = DateInterval(start: day(-(steps.count - 1)), end: day(1))
        var batch = HealthBatch(days: days)
        batch.daily[.steps] = steps.enumerated().map { DayValue(day: day($0.offset - (steps.count - 1)), value: $0.element) }
        batch.workouts = workouts
        return batch
    }

    private func workout(_ id: String, averageHeartRate: Double? = 140) -> WorkoutSummary {
        WorkoutSummary(id: id, start: day(0).addingTimeInterval(3600), duration: 1800, name: "Run",
                       symbol: "figure.run", energyKcal: 300, averageHeartRate: averageHeartRate)
    }

    private let health = HealthSourceID.appleHealth

    @Test func savesOnlyDaysWithDataAndUpdatesInPlace() async throws {
        try await importer.save(batch(steps: [nil, 4000, 5000]), from: health)
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 2)

        try await importer.save(batch(steps: [nil, 4000, 7000]), from: health)
        let summaries = try context.fetch(FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.day)]))
        #expect(summaries.map(\.steps) == [4000, 7000])
    }

    @Test func removesDuplicateDays() async throws {
        let key = DayKey.make(today, calendar: calendar)
        context.insert(DaySummary(day: today, dayKey: key, source: health))
        context.insert(DaySummary(day: today, dayKey: key, source: health))
        try context.save()
        try await importer.save(batch(steps: [6000]), from: health)
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 1)
    }

    /// A day imported 7 hours further east starts 7 hours earlier, before today's start here (#118).
    @Test func findsDaysStoredInAnotherTimeZone() async throws {
        let east = DaySummary(day: today.addingTimeInterval(-7 * 3600), dayKey: DayKey.make(today, calendar: calendar), source: health)
        east.steps = 3000
        context.insert(east)
        try context.save()
        #expect(try await StoredHealthData(container: container).daily(.steps, days: 1).map(\.value) == [3000])

        try await importer.save(batch(steps: [6000]), from: health)
        #expect(try context.fetch(FetchDescriptor<DaySummary>()).map(\.steps) == [6000])
    }

    @Test func syncsWorkoutsWithAppleHealth() async throws {
        try await importer.save(batch(steps: [1000], workouts: [workout("a"), workout("b")]), from: health)
        try await importer.save(batch(steps: [1000], workouts: [workout("b")]), from: health)
        let records = try context.fetch(FetchDescriptor<WorkoutRecord>())
        #expect(records.map(\.healthID) == ["b"])
    }

    @Test func storedDataFeedsCards() async throws {
        try await importer.save(batch(steps: [8000, 9000]), from: health)
        let values = try await StoredHealthData(container: container).daily(.steps, days: 3)
        #expect(values.map(\.value) == [nil, 8000, 9000])
    }

    @Test func storesOvernightVitals() async throws {
        var batch = batch(steps: [8000])
        batch.overnight = [OvernightVitals(wakeDay: today, hrv: 64, heartRate: 49)]
        try await importer.save(batch, from: health)
        let overnight = try await StoredHealthData(container: container).overnight(days: 2)
        #expect(overnight.map(\.hrv) == [nil, 64])
        #expect(overnight.map(\.heartRate) == [nil, 49])
    }

    @Test func savingOneSourceLeavesOthersAlone() async throws {
        try await importer.save(batch(steps: [1000], workouts: [workout("a")]), from: health)
        try await importer.save(batch(steps: [2000], workouts: [workout("x")]), from: "other")
        try await importer.save(batch(steps: [3000]), from: "other")
        let records = try context.fetch(FetchDescriptor<WorkoutRecord>())
        #expect(records.map(\.healthID) == ["a"])
        #expect(records.map(\.source) == [health])
        let summaries = try context.fetch(FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.source)]))
        #expect(summaries.map(\.steps) == [1000, 3000])
    }

    @Test func preferredSourceWinsAndOthersFillGaps() async throws {
        try await importer.save(batch(steps: [nil, 5000]), from: "other")
        try await importer.save(batch(steps: [4000, 6000]), from: "preferred")
        let stored = StoredHealthData(container: container, sources: [FakeSource(id: "preferred")])
        #expect(try await stored.daily(.steps, days: 2).map(\.value) == [4000, 6000])

        let reversed = StoredHealthData(container: container, sources: [FakeSource(id: "other"), FakeSource(id: "preferred")])
        #expect(try await reversed.daily(.steps, days: 2).map(\.value) == [4000, 5000])
    }

    @Test func eachSleepComesWholeFromTheFirstSourceWithIt() async throws {
        let hour: TimeInterval = 3600
        let night = { (wake: Int, stage: SleepStage?) in
            [SleepPeriod(start: self.day(wake) - hour, end: self.day(wake) + 3 * hour, stage: stage),
             SleepPeriod(start: self.day(wake) + 3 * hour, end: self.day(wake) + 7 * hour, stage: stage == nil ? nil : .rem)]
        }
        let nap = SleepPeriod(start: day(0) + 13 * hour, end: day(0) + 14 * hour, stage: .core)
        let health = FakeSource(id: HealthSourceID.appleHealth)
        health.sleep = night(-1, .core) + [nap]
        let garmin = FakeSource(id: GarminSource.sourceID)
        garmin.sleep = [SleepPeriod(start: day(-1) - 2 * hour, end: day(-1) + 6 * hour, stage: nil),
                        SleepPeriod(start: day(0) - 2 * hour, end: day(0) + 6 * hour, stage: nil)]
        let files = FakeSource(id: FITImport.sourceID)
        files.sleep = night(0, .deep)
        let stored = StoredHealthData(container: container, sources: [health, garmin, files])

        // Apple Health's night and nap, and Garmin's night Apple Health lacks; stages from the FIT file aren't mixed in.
        #expect(try await stored.sleepPeriods(in: DateInterval(start: day(-2), end: .now))
                == night(-1, .core) + [garmin.sleep[1], nap])
    }

    @Test func unreadableFITTimelineIsReplacedByTheNextImport() async throws {
        let timeline = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("not JSON".utf8).write(to: timeline)
        let window = DateInterval(start: day(-1), end: day(1))
        #expect(try await FITFileSource(timelineURL: timeline).sleepPeriods(in: window).isEmpty)

        var writer = FITWriter()
        writer.fileID()
        writer.message(275, [(253, 4, FITWriter.time(day(0) - 3600)), (0, 1, 2)])
        writer.message(275, [(253, 4, FITWriter.time(day(0) + 6 * 3600)), (0, 1, 1)])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).fit")
        try writer.bytes.write(to: file)
        _ = try await FITFileSource(timelineURL: timeline).read([file])
        #expect(try await FITFileSource(timelineURL: timeline).sleepPeriods(in: window)
                == [SleepPeriod(start: day(0) - 3600, end: day(0) + 6 * 3600, stage: .core)])
    }

    @Test func importedFITNightReachesSleepScore() async throws {
        // A week of 22:00 to 07:00 nights, each with two 6-minute awakenings: only a stage timeline counts them.
        // One night per file, as watches export them.
        let hour: TimeInterval = 3600
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for wake in -7...(-1) {
            var writer = FITWriter()
            writer.fileID()
            let bed = day(wake) - 2 * hour
            for (offset, level) in [(0, 2), (3 * hour, 1), (3 * hour + 360, 3), (5 * hour, 1), (5 * hour + 360, 4), (9 * hour, 1)] as [(TimeInterval, Int64)] {
                writer.message(275, [(253, 4, FITWriter.time(bed + offset)), (0, 1, level)])
            }
            try writer.bytes.write(to: folder.appendingPathComponent("sleep\(wake).fit"))
        }
        _ = try await importer.importFiles([folder])
        _ = try await importer.importFiles([folder])

        let stored = StoredHealthData(container: container, sources: importer.liveSources)
        let lastNight = try await stored.sleepPeriods(in: DateInterval(start: day(-2) + 12 * hour, end: day(-1) + 12 * hour))
        #expect(lastNight.map(\.stage) == [.core, .awake, .deep, .awake, .rem], "Importing the file again keeps one timeline")

        var builder = SnapshotBuilder(source: stored)
        builder.now = day(-1) + 12 * hour
        let result = try #require(try await builder.sleepScoreDays(1).first?.result)
        #expect(result.reason == "Woke up often")
    }

    @Test func heartRateComesPerDayFromTheFirstSourceWithIt() async throws {
        let hour = { (day: Int, bpm: Double) in TimedValue(date: self.day(day).addingTimeInterval(3600), value: bpm) }
        let health = FakeSource(id: HealthSourceID.appleHealth)
        health.heartRate = [hour(-1, 60)]
        let garmin = FakeSource(id: "garminConnect")
        garmin.heartRate = [hour(-2, 70), hour(-1, 71), hour(0, 72)]
        let stored = StoredHealthData(container: container, sources: [health, garmin])
        let window = DateInterval(start: day(-2), end: day(1))

        #expect(try await stored.heartRate(in: window) == [hour(-2, 70), hour(-1, 60), hour(0, 72)])
        #expect(garmin.heartRateAsked == [window])

        health.heartRate = [hour(-2, 60), hour(-1, 61), hour(0, 62)]
        _ = try await stored.heartRate(in: window)
        #expect(garmin.heartRateAsked.count == 1, "Not asked when Apple Health has every day")
    }

    @Test func importedWorkoutGetsHeartRateOverItsTime() async throws {
        let health = FakeSource(id: HealthSourceID.appleHealth)
        let garmin = FakeSource(id: "garminConnect")
        let start = day(-1).addingTimeInterval(8 * 3600)
        garmin.heartRate = [TimedValue(date: start.addingTimeInterval(-600), value: 70),
                            TimedValue(date: start.addingTimeInterval(300), value: 140),
                            TimedValue(date: start.addingTimeInterval(900), value: 160)]
        let stored = StoredHealthData(container: container, sources: [health, garmin])

        for source in ["garminConnect", "fitFiles"] {
            let workout = WorkoutSummary(id: source, start: start, duration: 1800, name: "Run", symbol: "figure.run",
                                         energyKcal: nil, averageHeartRate: nil, source: source)
            let detail = try await stored.workoutDetail(workout)
            #expect(detail.heartRate.map(\.value) == [140, 160], "\(source)")
            #expect(detail.maxHeartRate == 160)
        }
    }

    @Test func enteredProfileStandsInForAppleHealth() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        var stored = StoredHealthData(container: container, sources: [FakeSource(id: HealthSourceID.appleHealth)])
        stored.defaults = defaults
        #expect(try await stored.age() == nil)
        #expect(try await stored.biologicalSex() == nil)

        defaults.set(calendar.date(byAdding: .year, value: -40, to: day(-1))!.timeIntervalSince1970, forKey: EnteredProfile.birthDateKey)
        defaults.set(BiologicalSex.female.rawValue, forKey: EnteredProfile.sexKey)
        #expect(try await stored.age() == 40)
        #expect(try await stored.biologicalSex() == .female)
        // Entered values aren't a source's (#121).
        #expect(stored.providesProfile() == (age: false, sex: false))
        #expect(try await HealthProfile.load(from: stored).maxHeartRate == Resources.maxHeartRate(age: 40, highestRecorded: nil))
    }

    @Test func enteredAgeAndDaysFollowTheClock() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let birthday = calendar.date(from: DateComponents(year: 2020, month: 6, day: 15))!
        let birth = calendar.date(byAdding: .year, value: -40, to: birthday)!
        defaults.set(birth.timeIntervalSince1970, forKey: EnteredProfile.birthDateKey)
        var stored = StoredHealthData(container: container)
        stored.defaults = defaults
        stored.now = { birthday.addingTimeInterval(-1) }
        #expect(try await stored.age() == 39)
        stored.now = { birthday }
        #expect(try await stored.age() == 40)
        #expect(try await stored.daily(.steps, days: 2).map(\.day) == [calendar.date(byAdding: .day, value: -1, to: birthday)!, birthday])
    }

    @Test func sameNightFromTwoSourcesCountsOnce() async throws {
        var first = batch(steps: [nil])
        first.sleepNights = [SleepNight(wakeDay: today, stages: [.core: 5 * 3600, .deep: 3600], unspecified: 0)]
        var second = batch(steps: [nil])
        second.sleepNights = [SleepNight(wakeDay: today, stages: [:], unspecified: 8 * 3600)]
        try await importer.save(first, from: "preferred")
        try await importer.save(second, from: "other")
        let nights = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).sleepNights(days: 1)
        #expect(nights.map(\.asleep) == [6 * 3600])
    }

    @Test func sameWorkoutFromTwoSourcesCountsOnce() async throws {
        try await importer.save(batch(steps: [nil], workouts: [workout("watch", averageHeartRate: nil)]), from: "preferred")
        try await importer.save(batch(steps: [nil], workouts: [workout("band")]), from: "other")
        let workouts = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).workouts(days: 1)
        #expect(workouts.map(\.id) == ["watch"])
    }

    @Test func listsWhereDataCameFromByLastDay() async throws {
        var older = batch(steps: [5000, nil])
        older.origins[.steps] = [day(-1): ["iPhone", "Apple Watch"]]
        try await importer.save(older, from: health)
        var latest = batch(steps: [6000], workouts: [workout("run")])
        latest.workouts[0].origin = "Garmin Connect · Forerunner 265"
        latest.origins[.steps] = [today: ["Apple Watch"]]
        latest.origins[.hrv] = [today: ["Oura"]]
        try await importer.save(latest, from: health)

        let origins = try await StoredHealthData(container: container).origins()
        #expect(origins[.steps] == [DataOrigin(name: "Apple Watch", lastDay: today), DataOrigin(name: "iPhone", lastDay: day(-1))])
        #expect(origins[.hrv]?.map(\.name) == ["Oura"])
        #expect(origins[.workouts] == [DataOrigin(name: "Garmin Connect · Forerunner 265", lastDay: today)])
        #expect(origins[.sleep] == nil)
    }

    @Test func originsFollowTheSourceWhoseValuesAreUsed() async throws {
        var preferred = batch(steps: [4000])
        preferred.origins[.steps] = [today: ["Watch"]]
        var other = batch(steps: [5000])
        other.origins[.steps] = [today: ["Band"]]
        try await importer.save(other, from: "other")
        try await importer.save(preferred, from: "preferred")
        let origins = try await StoredHealthData(container: container, sources: [FakeSource(id: "preferred")]).origins()
        #expect(origins[.steps]?.map(\.name) == ["Watch"])
    }

    @Test func fileImportsAddUpAndRepeatingChangesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let run = folder.appendingPathComponent("run.fit"), hrv = folder.appendingPathComponent("hrv.fit")
        try FITImportTests.activity(start: day(0).addingTimeInterval(3600)).write(to: run)
        try FITImportTests.hrv([(day(0).addingTimeInterval(2 * 3600), 50)]).write(to: hrv)

        _ = try await importer.importFiles([run])
        _ = try await importer.importFiles([hrv])
        _ = try await importer.importFiles([run, hrv])
        let stored = StoredHealthData(container: container)
        #expect(try await stored.workouts(days: 1).map(\.name) == ["Run"])
        #expect(try await stored.overnight(days: 1).map(\.hrv) == [50])
        #expect(try context.fetchCount(FetchDescriptor<DaySummary>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutRecord>()) == 1)
    }

    @Test func importedHRVJoinsANightAppleHealthHasSleepFor() async throws {
        var fromHealth = batch(steps: [nil])
        fromHealth.overnight = [OvernightVitals(wakeDay: today, heartRate: 48, bedtime: today - 3600, wakeTime: today + 7 * 3600)]
        try await importer.save(fromHealth, from: health)
        var fromFile = batch(steps: [nil])
        fromFile.overnight = [OvernightVitals(wakeDay: today, hrv: 50)]
        try await importer.save(fromFile, from: FITImport.sourceID, merging: true)

        let nights = try await StoredHealthData(container: container, sources: [FakeSource(id: health)]).overnight(days: 1)
        #expect(nights.map(\.hrv) == [50])
        #expect(nights.map(\.heartRate) == [48])
        #expect(nights.map(\.bedtime) == [today - 3600])
    }

    @Test func reimportFillsInOriginOfKeptWorkouts() async throws {
        try await importer.save(batch(steps: [nil], workouts: [workout("run")]), from: health)
        var again = batch(steps: [nil], workouts: [workout("run")])
        again.workouts[0].origin = "Apple Watch"
        try await importer.save(again, from: health)
        #expect(try context.fetch(FetchDescriptor<WorkoutRecord>()).map(\.origin) == ["Apple Watch"])
    }
}

/// A source that only exists to set the merge order.
private final class FakeSource: HealthSource {
    let id: String
    var sleep: [SleepPeriod] = []
    var heartRate: [TimedValue] = []
    private(set) var heartRateAsked: [DateInterval] = []
    init(id: String) { self.id = id }
    var name: String { id }
    var isAvailable: Bool { true }
    func requestAuthorization() async throws {}
    func earliestSampleDate() async throws -> Date? { nil }
    func batch(for days: DateInterval) async throws -> HealthBatch { HealthBatch(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        heartRateAsked.append(interval)
        return heartRate.filter { interval.contains($0.date) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { sleep }
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func age() -> Int? { nil }
    func biologicalSex() -> BiologicalSex? { nil }
}

struct SourceMergeTests {
    private let calendar = Calendar.current
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func workout(_ id: String, offset: TimeInterval = 0, duration: TimeInterval = 3600,
                         energy: Double? = 400, heartRate: Double? = 140) -> WorkoutSummary {
        WorkoutSummary(id: id, start: start + offset, duration: duration, name: "Run", symbol: "figure.run",
                       energyKcal: energy, averageHeartRate: heartRate)
    }

    @Test func overlappingWorkoutsKeepTheMostDetailed() {
        let watch = workout("watch")
        let band = workout("band", offset: 120, heartRate: nil)
        #expect(SourceMerge.uniqueWorkouts([band, watch]).map(\.id) == ["watch"])
    }

    @Test func workoutsThatBarelyOverlapStaySeparate() {
        let run = workout("run")
        let walk = workout("walk", offset: 3000, duration: 1800)
        #expect(SourceMerge.uniqueWorkouts([run, walk]).map(\.id) == ["walk", "run"])
    }

    @Test func shortWorkoutInsideALongOneIsADuplicate() {
        let long = workout("long", duration: 7200)
        let short = workout("short", offset: 600, duration: 1200)
        #expect(SourceMerge.uniqueWorkouts([long, short]).map(\.id) == ["long"])
    }

    private func days(_ count: Int, before end: Date) -> [Date] {
        (1...count).reversed().map { calendar.date(byAdding: .day, value: -$0, to: end)! }
    }

    @Test func mainAppIsTheOneWithMostDays() {
        let end = calendar.startOfDay(for: start)
        let recent = days(10, before: end)
        let values = [
            "watch": recent.map { DayValue(day: $0, value: 50) },
            "band": recent.suffix(3).map { DayValue(day: $0, value: 70) },
        ]
        #expect(SourceMerge.rankByCoverage(values, endingBefore: end, calendar: calendar) == ["watch", "band"])
    }

    @Test func otherAppsFillDaysTheMainAppMissed() {
        let end = calendar.startOfDay(for: start)
        let recent = days(3, before: end)
        let values = [
            "watch": [DayValue(day: recent[0], value: 50), DayValue(day: recent[2], value: 52)],
            "band": recent.map { DayValue(day: $0, value: 70) },
        ]
        let merged = SourceMerge.firstAvailable(values, order: ["watch", "band"], days: recent)
        #expect(merged.map(\.value) == [50, 70, 52])
    }

    @Test func coverageTiesBreakByNameForAStableOrder() {
        let end = calendar.startOfDay(for: start)
        let day = days(1, before: end)
        let values = ["b": day.map { DayValue(day: $0, value: 1) }, "a": day.map { DayValue(day: $0, value: 2) }]
        #expect(SourceMerge.rankByCoverage(values, endingBefore: end, calendar: calendar) == ["a", "b"])
    }
}

/// Sample data as it looks just after midnight: nothing recorded yet for the night ending today.
private struct BeforeWakeUpSource: HealthDataSource {
    let base = SampleDataSource()
    let today = Calendar.current.startOfDay(for: .now)

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        try await base.daily(metric, days: days).map { $0.day == today ? DayValue(day: $0.day, value: nil) : $0 }
    }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        try await base.overnight(days: days).map { $0.wakeDay == today ? OvernightVitals(wakeDay: today) : $0 }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] {
        try await base.sleepNights(days: days).filter { $0.wakeDay != today }
    }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct AfterMidnightTests {
    private let builder = SnapshotBuilder(source: BeforeWakeUpSource())

    @Test func sleepShowsYesterdaysNight() async throws {
        for kind in [CardKind.sleepDuration, .sleepStages] {
            let snapshot = try await builder.snapshot(for: kind)
            #expect(snapshot.period == "Yesterday")
            #expect(snapshot.value != nil)
        }
    }

    @Test func workoutsCalendarKeepsEverySportOfADay() async throws {
        let snapshot = try await builder.snapshot(for: .last30Days)
        guard case .days(let days) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        let twoSports = try #require(days.first { $0.sports.count == 2 }, "Sample strength days add an evening walk")
        #expect(twoSports.sports.map(\.name) == ["Strength", "Walk"], "Longest first")
        #expect(twoSports.minutes == 80)
    }

    @Test func healthStatusShowsYesterdaysVitals() async throws {
        let snapshot = try await builder.snapshot(for: .healthStatus)
        #expect(snapshot.period == "Yesterday")
        #expect(snapshot.value != nil)
        guard case .vitals(let vitals) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        for vital in vitals {
            let measured = vital.state == .inRange || vital.state == .outOfRange
            #expect((vital.rating != nil) == measured, "\(vital.name): only measured vitals are colored")
            #expect((vital.rating == .good) == (vital.state == .inRange), "\(vital.name): green means in range")
        }
    }

    /// Each vital's tile opens a card the user can add, not a retired one or Health Status itself (#256).
    @Test func healthStatusTilesOpenTheirVitalsCards() async throws {
        let snapshot = try await builder.snapshot(for: .healthStatus)
        guard case .vitals(let vitals) = snapshot.detail else { Issue.record("\(snapshot.detail)"); return }
        #expect(vitals.map(\.card) == [.hrvStatus, .heartRate, .respiratoryRate, .oxygenSaturation, .wristTemperature])
        #expect(vitals.allSatisfy { CardKind.gallery.contains($0.card) })
    }

    @Test func todaysNightWinsOnceRecorded() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepStages)
        #expect(snapshot.period == "Last night")
    }
}

struct SeparateSleepTests {
    private let calendar = Calendar.current
    private var midnight: Date { calendar.startOfDay(for: .now) }
    private func at(_ hours: Double) -> Date { midnight.addingTimeInterval(hours * 3600) }

    @Test func napStaysOutOfTheNight() {
        let night = SleepPeriod(start: at(-1), end: at(7), stage: .core)
        let nap = SleepPeriod(start: at(14), end: at(14.75), stage: .core)
        #expect(SleepNight.mainSleep([nap, night], start: \.start, end: \.end) == [night])

        let napHRV = TimedValue(date: at(14.5), value: 90)
        let vitals = OvernightVitals.make(hrv: [napHRV], heartRate: [napHRV], sleep: [night, nap], calendar: calendar)
        #expect(vitals == [OvernightVitals(wakeDay: midnight, bedtime: at(-1), wakeTime: at(7))])
    }

    @Test func eveningDozeStaysOutOfTheNight() {
        let doze = SleepPeriod(start: at(-4.5), end: at(-4), stage: nil)
        let night = SleepPeriod(start: at(-1), end: at(7), stage: nil)
        #expect(SleepNight.mainSleep([doze, night], start: \.start, end: \.end) == [night])
    }

    @Test func wakingInTheNightKeepsOneNight() {
        let periods = [SleepPeriod(start: at(-1), end: at(3), stage: .core), SleepPeriod(start: at(3), end: at(4), stage: .awake),
                       SleepPeriod(start: at(5), end: at(7), stage: .rem)]
        #expect(SleepNight.mainSleep(periods, start: \.start, end: \.end) == periods)
    }
}

@MainActor
struct SleepChartTests {
    @Test func nightSplitsIntoStageHours() {
        let night = SleepNight(wakeDay: .now, stages: [.deep: 3600, .core: 7200, .rem: 1800, .awake: 900], unspecified: 1800)
        #expect(SleepStage.chartOrder.map { night.hours(in: $0) } == [1, 2.5, 0.5, 0.25])
    }

    @Test func sleepCardsChartSevenNights() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepStages)
        guard case .sleep(let nights, _) = snapshot.chart else { Issue.record("Expected a sleep chart"); return }
        #expect(nights.count == 7)
        #expect(nights.last??.stages[.deep] != nil)
    }
}

struct IntensityMinutesTests {
    private func values(_ heartRates: [Double]) -> [TimedValue] {
        heartRates.enumerated().map { TimedValue(date: Date(timeIntervalSince1970: Double($0.offset) * 300), value: $0.element) }
    }

    /// Resting 60 and max 180: moderate from 108 bpm, vigorous from 132.
    @Test func vigorousCountsDoubleAndLightIsIgnored() {
        let total = IntensityMinutes.total(heartRate: values([100, 107, 108, 131, 132, 170]), restingHeartRate: 60, maxHeartRate: 180)
        #expect(total == 2 * 5 + 2 * 10)
    }

    @Test func noReserveCountsNothing() {
        #expect(IntensityMinutes.total(heartRate: values([150]), restingHeartRate: 180, maxHeartRate: 180) == 0)
    }

    @Test func cardShowsTheLast7DaysAgainstTheTarget() async throws {
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        builder.goals = GoalHistory([GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: day, reason: .edit)])
        let snapshot = try await builder.snapshot(for: .intensityMinutes)
        #expect(snapshot.period == "Last 7 days")
        let total = try await builder.intensityDays(7).compactMap(\.value).reduce(0, +)
        #expect(snapshot.value == total.formatted(.number.precision(.fractionLength(0))))
        let comparison = try #require(snapshot.comparison)
        #expect(comparison.contains("of 60"))
        #expect(SnapshotBuilder.intensityGoalComparison(60, goal: 60, isLearning: false) == "60 of 60 · Goal reached")

        builder.goals = GoalHistory()
        let unset = try await builder.snapshot(for: .intensityMinutes)
        #expect(unset.value == snapshot.value)
        #expect(unset.comparison == nil && unset.recommendation == nil)
    }

    /// Below the goal the card says what is left, never a negative count; at or above it, that it's reached (#288).
    @Test func goalShortfallReadsAsStepsToGo() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 10_000, decimals: 0) == "2,000 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9_999.6, goal: 10_000, decimals: 0) == "1 to go · goal 10,000")
        #expect(SnapshotBuilder.goalComparison(9.7, goal: 10, decimals: 1) == "0.3 to go · goal 10.0")
        #expect(SnapshotBuilder.goalComparison(10_000, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.goalComparison(12_500, goal: 10_000, decimals: 0) == "Goal reached")
        #expect(SnapshotBuilder.learningProgress("8,000", of: "10,000") == "8,000 of 10,000 · Learning")
    }

    /// The card, the walking advice, the check-in and the follow-up give the same steps left for the same total and
    /// goal: the shown goal less the shown total, on either side of a rounding tie (#292).
    @Test(arguments: [(6_250.7, "1,749"), (6_250.4, "1,750"), (6_250.5, "1,750"), (6_251.5, "1,748"), (7_999.6, "1")])
    func stepsLeftAgreeEverywhere(total: Double, left: String) {
        #expect(SnapshotBuilder.goalComparison(total, goal: 8_000, decimals: 0) == "\(left) to go · goal 8,000")
        #expect(Recommendations.steps(today: total, goal: 8_000).reason.hasPrefix("\(left) steps to today's goal"))
        let remaining = GoalProgress.remaining(total, goal: 8_000)
        #expect(remaining.map { $0.formatted(.number.precision(.fractionLength(0))) } == left)
        // The follow-up picks its wording by day; the one with the steps left comes up within a week.
        let missed = (0..<7).map { offset in
            ReportText.steps(goal: 8_000, steps: total, .missed, .yesterday,
                             day: Calendar.current.date(byAdding: .day, value: offset, to: .now)!, calendar: .current)
        }
        #expect(missed.contains { $0.hasPrefix("\(left) steps short") }, "\(missed)")
    }

    /// At or past the goal by the raw total it's reached, and the excess counts from the shown amounts.
    @Test func stepsGoalReachedOnlyAtTheGoal() {
        #expect(SnapshotBuilder.goalComparison(8_000, goal: 8_000, decimals: 0) == "Goal reached")
        #expect(Recommendations.steps(today: 8_000.4, goal: 8_000).reason == "8,000 steps today, right on your goal.")
        #expect(Recommendations.steps(today: 8_250.7, goal: 8_000).reason == "8,251 steps today, 251 over your goal of 8,000.")
        #expect(Recommendations.steps(today: 7_999.6, goal: 8_000).text == "Walk about 1 more minute")
        #expect(GoalProgress.remaining(9.96, goal: 10, decimals: 1) == 0.1, "Shows 10.0, still a tenth to go")
        #expect(SnapshotBuilder.goalComparison(149.7, goal: 150, decimals: 0) == "1 to go · goal 150")
        #expect(ReportText.tomorrow(workouts: 0, workoutsGoal: nil, intensityMinutes: 149.7, intensityGoal: 150)
                == "Tomorrow: your week still needs 1 intensity minutes. A good night tonight sets them up.")
    }

    /// A highest recorded heart rate barely above resting isn't used as max; Apple's exercise minutes are (#172).
    @Test func tooLowMaxHeartRateFallsBackToExerciseMinutes() async throws {
        let source = LowMaxSource()
        let minutes = try await SnapshotBuilder(source: source).intensityDays(7).map(\.value)
        #expect(minutes == (try await source.daily(.exerciseMinutes, days: 7)).map(\.value))
    }
}

/// Sample data with 30 exercise minutes only every `every` days (third by default), counted by date. The other days
/// have steps but no resting heart rate or stand hours, as if the watch was worn only on exercise days (#173); with
/// `wornEveryDay` they keep both, as if Apple Health logged no exercise on worn rest days (#235).
struct SparseExerciseSource: HealthDataSource {
    let base = SampleDataSource()
    var wornEveryDay = false
    var every = 3
    private func onExerciseDays(_ series: [DayValue], value: (DayValue) -> Double?) -> [DayValue] {
        series.map { day in
            let ordinal = Calendar.current.ordinality(of: .day, in: .era, for: day.day) ?? 0
            return DayValue(day: day.day, value: ordinal.isMultiple(of: every) ? value(day) : nil)
        }
    }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let series = try await base.daily(metric, days: days)
        switch metric {
        case .exerciseMinutes: return onExerciseDays(series) { _ in 30 }
        case .restingHeartRate where !wornEveryDay: return onExerciseDays(series, value: \.value)
        default: return series
        }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] {
        let series = try await base.standHours(days: days)
        return wornEveryDay ? series : onExerciseDays(series, value: \.value)
    }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

/// Sample data with steady steps (8,000) and exercise (30 minutes) each day, except 100 steps and 1 minute on the
/// last day asked for, like a morning.
private struct MorningSource: HealthDataSource {
    let base = SampleDataSource()
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let series = try await base.daily(metric, days: days)
        let (steady, last): (Double, Double)
        switch metric {
        case .steps: (steady, last) = (8_000, 100)
        case .exerciseMinutes: (steady, last) = (30, 1)
        default: return series
        }
        return series.enumerated().map { DayValue(day: $0.element.day, value: $0.offset == days - 1 ? last : steady) }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

/// Sample data (resting about 54) with no age and a highest heart rate of 70, too close to resting to set zones.
private struct LowMaxSource: HealthDataSource {
    let base = SampleDataSource()
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { 70 }
}

struct HRVStatusTests {
    /// 20 nights of 58 and 62 ms: ln SD ≈ 0.034, so the 0.05 floor applies and the baseline is the geometric
    /// mean 59.97 × e^±0.025, about 58.49–61.48.
    private let history: [Double?] = (0..<20).map { $0.isMultiple(of: 2) ? 58 : 62 }

    private func status(window: [Double?], history: [Double?]? = nil) -> HRVStatus.Result? {
        let nights = (history ?? self.history) + window
        return HRVStatus.status(nights: nights, endingAt: nights.count - 1)
    }

    @Test func calibratingWithoutTwoWeeksOfBaseline() {
        #expect(status(window: Array(repeating: 60, count: 7), history: Array(repeating: 60, count: 13)) == nil)
    }

    @Test func calibratingWithFewerThanThreeNightsInTheWindow() {
        #expect(status(window: [60, nil, nil, nil, nil, nil, 60]) == nil)
    }

    @Test func averageInsideBaselineIsBalanced() async throws {
        let result = try #require(status(window: Array(repeating: 61, count: 7)))
        #expect(result.state == .balanced)
        #expect(abs(result.baseline.lowerBound - 58.487) < 0.01)
        #expect(abs(result.baseline.upperBound - 61.484) < 0.01)
    }

    @Test func averageAboveOrSlightlyBelowIsUnbalanced() async throws {
        #expect(try #require(status(window: Array(repeating: 66, count: 7))).state == .unbalanced)
        #expect(try #require(status(window: Array(repeating: 57.5, count: 7))).state == .unbalanced)
    }

    /// More than one SD (0.05 in ln terms) below the baseline mean: 54 ms is ln −0.105.
    @Test func averageWellBelowIsLow() async throws {
        #expect(try #require(status(window: Array(repeating: 54, count: 7))).state == .low)
        #expect(try #require(status(window: Array(repeating: 50, count: 7))).state == .low)
    }

    @Test func missingNightsAreSkipped() async throws {
        let result = try #require(status(window: [nil, 61, nil, 61, nil, 61, 61]))
        #expect(abs(result.average - 61) < 1e-9)
    }
}

@MainActor
struct RecoveryTests {
    /// ln SD ≈ 0.035, below the 0.05 floor, so HRV is off below the geometric mean × e^−0.05 ≈ 57.99 ms.
    private let hrvHistory: [Double] = [58, 62, 60, 64, 60, 58, 62, 60, 64, 62]
    /// Mean 54, SD ≈ 0.82 → 3 bpm floor, so resting HR is off above 57.
    private let rhrHistory: [Double] = [54, 55, 53, 54, 55, 53, 54, 54, 55, 53]
    /// Mean 14.5, SD ≈ 0.2 → 1 breath floor, so breathing is off above 15.5.
    private let breathingHistory: [Double] = [14.2, 14.6, 14.4, 14.8, 14.5, 14.3, 14.7, 14.5]

    private func input(hrv: Double? = 61, rhr: Double? = 54, asleep: TimeInterval? = 8 * 3600,
                       breathing: Double? = nil) -> Recovery.Input {
        Recovery.Input(hrv: hrv, hrvHistory: hrv == nil ? [] : hrvHistory, restingHeartRate: rhr,
                       restingHeartRateHistory: rhr == nil ? [] : rhrHistory, asleep: asleep,
                       respiratoryRate: breathing, respiratoryRateHistory: breathing == nil ? [] : breathingHistory)
    }

    @Test func calibratingWithoutEnoughHistory() {
        let input = Recovery.Input(hrv: 60, hrvHistory: [60, 61], restingHeartRate: 54, restingHeartRateHistory: [54], asleep: 8 * 3600)
        #expect(Recovery.status(input) == nil)
    }

    @Test func nothingOffIsGood() async throws {
        let result = try #require(Recovery.status(input(breathing: 14.6)))
        #expect(result == Recovery.Result(rating: .good, measured: 4, inRange: 4, reason: "Close to your normal"))
    }

    /// One night's HRV and resting HR flag a full SD from the baseline, and only in the direction of fatigue.
    @Test func hrvAndRestingHeartRateFlagAtOneSD() async throws {
        #expect(try #require(Recovery.status(input(hrv: 58.1))).rating == .good)
        #expect(try #require(Recovery.status(input(hrv: 59.3))).rating == .good, "Past 0.5 SD but within 1 SD")
        #expect(try #require(Recovery.status(input(hrv: 57.9))).reason == "HRV below baseline")
        #expect(try #require(Recovery.status(input(hrv: 80))).rating == .good, "High HRV isn't a fatigue sign")
        #expect(try #require(Recovery.status(input(rhr: 56.9))).rating == .good)
        #expect(try #require(Recovery.status(input(rhr: 57.1))).reason == "Resting HR above baseline")
        #expect(try #require(Recovery.status(input(rhr: 48))).rating == .good, "Low resting HR isn't a fatigue sign")
    }

    /// The 3 bpm floor, the Resting Heart Rate card's minimum distance: a very steady baseline doesn't flag
    /// a couple of beats.
    @Test func restingHeartRateNeedsThreeBeatsAboveASteadyBaseline() async throws {
        func status(_ rhr: Double) -> Recovery.Result? {
            Recovery.status(Recovery.Input(hrv: nil, hrvHistory: [], restingHeartRate: rhr,
                                           restingHeartRateHistory: Array(repeating: 54, count: 10), asleep: nil))
        }
        #expect(try #require(status(56)).rating == .good)
        #expect(try #require(status(58)).reason == "Resting HR above baseline")
    }

    /// AASM/SRS: at least 7 hours.
    @Test func sleepUnderSevenHoursIsOff() async throws {
        #expect(try #require(Recovery.status(input(asleep: 7 * 3600))).rating == .good)
        let short = try #require(Recovery.status(input(asleep: 7 * 3600 - 60)))
        #expect(short.rating == .fair)
        #expect(short.reason == "Short sleep")
    }

    @Test func onlyRaisedBreathingIsOff() async throws {
        #expect(try #require(Recovery.status(input(breathing: 15.4))).rating == .good)
        #expect(try #require(Recovery.status(input(breathing: 12))).rating == .good)
        #expect(try #require(Recovery.status(input(breathing: 15.6))).reason == "Breathing rate up")
    }

    @Test func twoOrMoreOffIsPoorAndCounted() async throws {
        let result = try #require(Recovery.status(input(hrv: 50, rhr: 58, asleep: 5 * 3600, breathing: 17)))
        #expect(result == Recovery.Result(rating: .poor, measured: 4, inRange: 0, reason: "HRV below baseline · 3 more factors"))
        #expect(try #require(Recovery.status(input(hrv: 50, asleep: 6 * 3600))).rating == .poor)
    }

    @Test func missingHRVUsesRestingHeartRateAlone() async throws {
        let result = try #require(Recovery.status(input(hrv: nil, asleep: nil)))
        #expect(result == Recovery.Result(rating: .good, measured: 1, inRange: 1, reason: "Close to your normal"))
    }
}

@MainActor
struct OvernightVitalsTests {
    @Test func usesOnlyReadingsTakenWhileAsleep() async throws {
        let calendar = Calendar.current
        let wakeDay = calendar.startOfDay(for: .now)
        func at(_ hours: Double) -> Date { wakeDay.addingTimeInterval(hours * 3600) }
        let sleep = [
            SleepPeriod(start: at(-1), end: at(3), stage: .core),
            SleepPeriod(start: at(3), end: at(3.5), stage: .awake),
            SleepPeriod(start: at(3.5), end: at(7), stage: .deep),
        ]
        let hrv = [TimedValue(date: at(-3), value: 20), TimedValue(date: at(2), value: 60),
                   TimedValue(date: at(5), value: 70), TimedValue(date: at(12), value: 30)]
        let heartRate = [TimedValue(date: at(1), value: 52), TimedValue(date: at(3.2), value: 45),
                         TimedValue(date: at(5), value: 49), TimedValue(date: at(10), value: 40)]
        let nights = OvernightVitals.make(hrv: hrv, heartRate: heartRate, sleep: sleep, calendar: calendar)
        #expect(nights == [OvernightVitals(wakeDay: wakeDay, hrv: 65, heartRate: 49, bedtime: at(-1), wakeTime: at(7))])
    }

    @Test func eveningSleepCountsTowardNextMorning() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(23.5 * 3600), calendar: calendar) == tomorrow)
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(7 * 3600), calendar: calendar) == today)
        #expect(SleepNight.wakeDay(forEnd: today.addingTimeInterval(14 * 3600), calendar: calendar) == today)
    }

    /// 60 nights, 23:00–07:00. App "a" has HRV and heart rate on 4 of them; app "b" has heart rate on every night.
    private struct TwoApps {
        let calendar = Calendar.current
        let days: [Date]
        let sleep: [SleepPeriod]
        let hrv: [String: [TimedValue]]
        let heartRate: [String: [TimedValue]]
        let all: [TimedValue]

        init() {
            let days = Calendar.current.dayStarts(60, endingOn: .now)
            self.days = days
            sleep = days.map { SleepPeriod(start: $0.addingTimeInterval(-3600), end: $0.addingTimeInterval(7 * 3600), stage: .core) }
            let hrvNights = [10, 30, 50, 58].map { days[$0] }
            hrv = ["a": hrvNights.map { TimedValue(date: $0.addingTimeInterval(2 * 3600), value: 40) }]
            let fromB = days.map { TimedValue(date: $0.addingTimeInterval(3 * 3600), value: 50) }
            let fromA = hrvNights.map { TimedValue(date: $0.addingTimeInterval(4 * 3600), value: 55) }
            heartRate = ["a": fromA, "b": fromB]
            all = (fromA + fromB).sorted { $0.date < $1.date }
        }

        /// Nights from `first` to `last` read at once, keeping only that span as a source's read does.
        func read(_ first: Int, _ last: Int) -> [Date: OvernightVitals] {
            let start = days[first], end = calendar.dayStart(byAdding: 1, to: days[last])
            let window = DateInterval(start: start.addingTimeInterval(-12 * 3600), end: end)
            let coverageStart = min(window.start, calendar.dayStart(byAdding: -SourceMerge.coverageDays, to: start))
            func inWindow(_ values: [TimedValue], from: Date) -> [TimedValue] { values.filter { $0.date >= from && $0.date < window.end } }
            let nights = OvernightVitals.make(hrv: hrv.mapValues { inWindow($0, from: coverageStart) },
                                              heartRate: heartRate.mapValues { inWindow($0, from: window.start) },
                                              allHeartRate: inWindow(all, from: window.start),
                                              sleep: sleep.filter { $0.end > window.start && $0.start < window.end }, calendar: calendar).nights
            return Dictionary(uniqueKeysWithValues: nights.filter { $0.wakeDay >= start && $0.wakeDay < end }.map { ($0.wakeDay, $0) })
        }
    }

    /// An app with HRV on a few nights used to take every night's heart rate with it, leaving the rest without (#261).
    @Test func nightsWithoutTheHRVAppsHeartRateUseEveryApps() {
        let apps = TwoApps()
        let nights = apps.read(0, 59)
        #expect(nights.count == 60)
        #expect(nights.values.allSatisfy { $0.heartRate != nil })
        #expect(nights[apps.days[30]]?.heartRate == 55, "The HRV app's own heart rate on its nights")
        #expect(nights[apps.days[30]]?.hrv == 40)
        #expect(nights[apps.days[31]]?.heartRate == 50)
    }

    /// The history import reads a year at a time and a refresh 3 days; both must store the same night (#261).
    @Test func aNightIsTheSameWhateverTheSpanReadWithIt() {
        let apps = TwoApps()
        let whole = apps.read(0, 59)
        var single: [Date: OvernightVitals] = [:]
        for index in 0..<60 { single.merge(apps.read(index, index)) { first, _ in first } }
        var chunked: [Date: OvernightVitals] = [:]
        for start in stride(from: 0, to: 60, by: 7) { chunked.merge(apps.read(start, min(start + 6, 59))) { first, _ in first } }
        #expect(single == whole)
        #expect(chunked == whole)
    }

    @Test func nightsNameTheHRVAppOnlyForItsOwnValues() {
        let apps = TwoApps()
        let start = apps.days[0], end = apps.calendar.dayStart(byAdding: 1, to: apps.days[59])
        let sources = OvernightVitals.make(hrv: apps.hrv, heartRate: apps.heartRate, allHeartRate: apps.all,
                                           sleep: apps.sleep, calendar: apps.calendar).sources
            .filter { $0.key >= start && $0.key < end }
        #expect(Set(sources.keys) == Set([10, 30, 50, 58].map { apps.days[$0] }))
        #expect(Set(sources.values) == ["a"])
    }
}

@MainActor
struct ResourcesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func hours(_ value: Double) -> Date { start.addingTimeInterval(value * 3600) }

    private func run(_ length: Double, heartRate: Double?, sleep: [SleepPeriod] = [], workouts: [DateInterval] = [],
                     startLevel: Double = 50) -> [TimedValue] {
        let interval = DateInterval(start: start, end: hours(length))
        let samples = heartRate.map { bpm in
            stride(from: 0, to: length * 3600, by: Resources.step).map { TimedValue(date: start.addingTimeInterval($0), value: bpm) }
        } ?? []
        return Resources.timeline(interval: interval, heartRate: samples, sleep: sleep, workouts: workouts,
                                  restingHeartRate: 55, maxHeartRate: 185, startLevel: startLevel)
    }

    @Test func sleepCharges() async throws {
        let night = [SleepPeriod(start: start, end: hours(8), stage: .core)]
        let level = try #require(run(8, heartRate: 50, sleep: night, startLevel: 20).last).value
        #expect(level > 70)
    }

    /// Being awake costs about 4 an hour: 10 hours take 80 to about 40.
    @Test func calmDayDrainsSlowly() async throws {
        let level = try #require(run(10, heartRate: 65, startLevel: 80).last).value
        #expect(level < 80 && level > 35)
    }

    @Test func calmDaytimeRestCharges() async throws {
        let level = try #require(run(2, heartRate: 56, startLevel: 50).last).value
        #expect(level > 50)
    }

    @Test func workoutDrainsMoreThanRest() async throws {
        let workout = [DateInterval(start: start, duration: 3600)]
        let worked = try #require(run(1, heartRate: 150, workouts: workout, startLevel: 80).last).value
        let rested = try #require(run(1, heartRate: 60, startLevel: 80).last).value
        #expect(worked < rested - 10)
    }

    @Test func staysWithinZeroAndHundred() {
        let night = [SleepPeriod(start: start, end: hours(24), stage: .deep)]
        #expect(run(24, heartRate: 45, sleep: night, startLevel: 90).allSatisfy { $0.value <= 100 })
        let workout = [DateInterval(start: start, duration: 24 * 3600)]
        #expect(run(24, heartRate: 180, workouts: workout, startLevel: 10).allSatisfy { $0.value >= 0 })
    }

    // Simulated days for the balance bounds of #243: resting 55, max 180, heart rate every 5 minutes, 58 bpm asleep.
    // Hours count from `start`, the midnight that begins day 0.

    /// Ordinary waking heart rate: 65–85 bpm, with 12:00–13:00 and 17:00–18:00 at 95–110.
    private func ordinaryHeartRate(_ hour: Double, step: Int) -> Double {
        (12..<13).contains(hour) || (17..<18).contains(hour) ? [95, 100, 105, 110][step % 4] : [65, 70, 75, 80, 85][step % 5]
    }

    /// 15% deep, 60% core and 25% REM, in that order: 75, 285 and 120 minutes of an 8-hour night.
    private func stagedNight(bed: Double, wake: Double) -> [SleepPeriod] {
        let length = wake - bed
        let deepEnd = bed + length * 75 / 480, coreEnd = bed + length * 360 / 480
        return [SleepPeriod(start: hours(bed), end: hours(deepEnd), stage: .deep),
                SleepPeriod(start: hours(deepEnd), end: hours(coreEnd), stage: .core),
                SleepPeriod(start: hours(coreEnd), end: hours(wake), stage: .rem)]
    }

    private func simulate(from first: Double, to last: Double, sleep: [SleepPeriod], unstagedCharges: [Date: Double] = [:],
                          workouts: [DateInterval] = [], workoutHeartRate: Double = 150,
                          awake: (Double) -> Double? = { _ in nil }, startLevel: Double = 50) -> [Resources.Step] {
        let interval = DateInterval(start: hours(first), end: hours(last))
        let heartRate = stride(from: interval.start, to: interval.end, by: Resources.step).enumerated().map { index, date in
            let time = date.timeIntervalSince(start) / 3600
            let hour = time.truncatingRemainder(dividingBy: 24) + (time < 0 ? 24 : 0)
            let bpm = if sleep.contains(where: { $0.start <= date && date < $0.end }) { 58.0 }
                else if workouts.contains(where: { $0.contains(date) }) { workoutHeartRate }
                else { awake(time) ?? ordinaryHeartRate(hour, step: index) }
            return TimedValue(date: date, value: bpm)
        }
        return Resources.steps(interval: interval, heartRate: heartRate, sleep: sleep, unstagedCharges: unstagedCharges,
                               workouts: workouts, restingHeartRate: 55, maxHeartRate: 180, startLevel: startLevel)
    }

    private func level(_ steps: [Resources.Step], at hour: Double) throws -> Double {
        try #require(steps.first { $0.date == hours(hour) }).level
    }

    /// 23:00 the evening before `day` to 07:00.
    private func ordinaryNight(_ day: Int) -> [SleepPeriod] {
        stagedNight(bed: Double(24 * day) - 1, wake: Double(24 * day) + 7)
    }

    /// 8-hour nights from 23:00 and 16 ordinary hours awake: full by morning, 15–35 at bedtime, never empty (#243).
    @Test func ordinaryDaysBalance() throws {
        let nights = (0..<5).flatMap(ordinaryNight)
        let steps = simulate(from: -1, to: 4 * 24 + 23, sleep: nights)
        for day in 3...4 {
            #expect(try level(steps, at: Double(24 * day + 7)) >= 90)
            let bedtime = try level(steps, at: Double(24 * day + 23))
            #expect(bedtime >= 15 && bedtime <= 35, "\(bedtime)")
        }
        #expect(steps.allSatisfy { $0.level > 0 })

        // The same nights without stage detail charge the flat rate, and still balance.
        let unstaged = (0..<5).map { (day: Int) -> SleepPeriod in
            SleepPeriod(start: hours(Double(24 * day) - 1), end: hours(Double(24 * day) + 7), stage: nil)
        }
        let flat = simulate(from: -1, to: 4 * 24 + 23, sleep: unstaged)
        #expect(try level(flat, at: 4 * 24 + 7) >= 90)
        let bedtime = try level(flat, at: 4 * 24 + 23)
        #expect(bedtime >= 15 && bedtime <= 35, "\(bedtime)")
    }

    /// After ordinary days, a 5-hour night, an hour's workout at 150 bpm and a busy day empty the level by evening,
    /// but it eases toward the floor instead of sitting on it.
    @Test func hardDayOnShortSleepApproachesEmpty() throws {
        let nights: [SleepPeriod] = (0..<3).flatMap(ordinaryNight)
            + stagedNight(bed: 3 * 24 + 2, wake: 3 * 24 + 7)
        let workout = DateInterval(start: hours(3 * 24 + 8), duration: 3600)
        // Up until 02:00 at 75 bpm, then 80 bpm with 6 busy hours at 105.
        let steps = simulate(from: -1, to: 4 * 24, sleep: nights, workouts: [workout]) { time in
            let hour = time - 3 * 24
            guard hour >= -1 else { return nil }
            if hour < 2 { return 75 }
            return [11..<14, 15..<17, 19..<20].contains { $0.contains(hour) } ? 105 : 80
        }
        #expect(try level(steps, at: 3 * 24 + 18) > 0)
        #expect(try level(steps, at: 3 * 24 + 22) < 10)
        #expect(steps.allSatisfy { $0.level > 0 }, "Eases toward 0 instead of reaching it")
    }

    /// A full night takes a low evening level to 90 or more, with or without stage detail.
    @Test func fullNightRefillsFromLow() throws {
        let staged = simulate(from: 0, to: 8, sleep: stagedNight(bed: 0, wake: 8), startLevel: 20)
        #expect(try #require(staged.last).level >= 90)
        let unstaged = simulate(from: 0, to: 8, sleep: [SleepPeriod(start: start, end: hours(8), stage: nil)], startLevel: 20)
        #expect(try #require(unstaged.last).level >= 90)
    }

    /// A Garmin night, one period without stages, charges by its stage totals: as much as the same stages in
    /// order, and less when the totals hold awake time.
    @Test func unstagedNightChargesByStageTotals() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: 75 * 60, .core: 285 * 60, .rem: 120 * 60], unspecified: 0)
        let period = [SleepPeriod(start: start, end: hours(8), stage: nil)]
        let staged = try #require(simulate(from: 0, to: 8, sleep: stagedNight(bed: 0, wake: 8), startLevel: 0).last).level
        let charge = Resources.sleepCharge(night, over: 8 * 3600)
        let byTotals = try #require(simulate(from: 0, to: 8, sleep: period, unstagedCharges: [start: charge], startLevel: 0).last).level
        #expect(abs(byTotals - staged) < 0.01, "\(byTotals) vs \(staged)")

        let restless = SleepNight(wakeDay: start, stages: [.deep: 75 * 60, .core: 165 * 60, .rem: 120 * 60, .awake: 120 * 60],
                                  unspecified: 0)
        let lessCharge = Resources.sleepCharge(restless, over: 8 * 3600)
        let awake = try #require(simulate(from: 0, to: 8, sleep: period, unstagedCharges: [start: lessCharge], startLevel: 0).last)
        #expect(awake.level < byTotals - 10)
    }

    /// Within 2% of the reserve above resting is rest (#247); 75 bpm (16%) is only being awake; 100 bpm (36%) is raised.
    @Test func heartRateSharesPickTheCause() throws {
        let interval = DateInterval(start: start, end: hours(1))
        func cause(_ bpm: Double) throws -> (Resources.Cause, Double) {
            let samples = [TimedValue(date: start, value: bpm)]
            let step = try #require(Resources.steps(interval: interval, heartRate: samples, sleep: [], workouts: [],
                                                    restingHeartRate: 55, maxHeartRate: 180, startLevel: 50).first)
            return (step.cause, step.change)
        }
        let rest = try cause(57)
        #expect(rest.0 == .rest && rest.1 > 0)
        let calm = try cause(75)
        #expect(calm.0 == .awake)
        let raised = try cause(100)
        #expect(raised.0 == .raisedHeartRate && raised.1 < calm.1)
    }

    /// While the drain eases near empty, each step still reports the change actually applied.
    @Test func contributionsAddUpWhileEasing() throws {
        let workout = DateInterval(start: start, duration: 3 * 3600)
        let steps = simulate(from: 0, to: 4, sleep: [], workouts: [workout], workoutHeartRate: 170, startLevel: 25)
        let amounts = Resources.contributions(steps, from: start)
        #expect(abs(amounts.values.reduce(0, +) - (steps.last!.level - steps.first!.level)) < 0.000_1)
        #expect(steps.last!.level > 0 && steps.last!.level < 5)
    }

    @Test func maxHeartRateFromAgeFirst() {
        #expect(Resources.maxHeartRate(age: 60, highestRecorded: nil) == 166, "Tanaka: 208 − 0.7 × age, not 220 − age")
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: 195) == 195)
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: nil) == nil)
    }

    /// Age 40 gives 180; a higher recorded maximum raises it by at most 20 bpm (#241).
    @Test func recordedMaxHeartRateRaisesTheFormula() {
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: nil) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 170) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 180) == 180)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 188) == 188)
        #expect(Resources.maxHeartRate(age: 40, highestRecorded: 230) == 200)
    }

    /// The highest heart rate reached on 3 days, so one artefact day doesn't count (#241).
    @Test func highestRecordedIsReachedOnThreeDays() {
        #expect(HealthKitReader.highestReachedOnSeveralDays([150, 205, 160, 170]) == 160)
        #expect(HealthKitReader.highestReachedOnSeveralDays([205, 150, 204, 203]) == 203)
        #expect(HealthKitReader.highestReachedOnSeveralDays([170, 205]) == 205)
        #expect(HealthKitReader.highestReachedOnSeveralDays([]) == nil)
    }
}

@MainActor
struct SleepNeedTests {
    /// AASM/SRS (Watson et al. 2015): adults need at least 7 hours.
    @Test func needIsTheSevenHourGuideline() {
        #expect(SleepNeed.baseline == 7 * 3600)
        #expect(Recovery.minimumSleep == SleepNeed.baseline)
    }

    @Test func shortfallCountsOnlyNightsBelowTheirNeed() {
        let shortfalls = SleepNeed.shortfalls(asleep: [6 * 3600, nil, 7 * 3600, 9 * 3600, 7.5 * 3600],
                                              need: [7 * 3600, 7 * 3600, 7 * 3600, 7 * 3600, 8 * 3600])
        #expect(shortfalls.map { $0 / 3600 } == [1, 0, 0, 0, 0.5])
    }

    /// Van Dongen et al. 2003: deficits build over 14 nights. Long nights don't pay it back early.
    @Test func debtSumsTheLastFourteenNights() {
        let shortfalls: [TimeInterval] = [3600] + Array(repeating: 0, count: 13) + [1800, 0]
        let debt = SleepNeed.debt(shortfalls: shortfalls)
        #expect(debt[0] == 3600)
        #expect(debt[13] == 3600, "Still inside the 14-night window")
        #expect(debt[14] == 1800, "The first night has dropped out")
        #expect(debt[15] == 1800)
    }

    @Test func cardShowsNeedDebtAndAWeekOfShortfalls() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        let snapshot = try await builder.snapshot(for: .sleepNeed)
        let need = try await builder.personalSleepNeed()
        #expect(SleepNeed.range(age: nil).contains(need) && need > SleepNeed.baseline, "Learned from the sample's weekend nights")
        #expect(snapshot.value == DurationText.hoursMinutes(need))
        guard case .bars(let shortfalls, _, _) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(shortfalls.count == 7)
    }
}

@MainActor
struct SleepConsistencyTests {
    /// Noon; nights are placed in hours after it, so 11 is 23:00 and 19 is 07:00 the next morning.
    private let noon = Date(timeIntervalSince1970: 1_700_000_000)

    private func night(_ day: Int, from start: Double, to end: Double, stage: SleepStage? = .core) -> SleepPeriod {
        SleepPeriod(start: noon.addingTimeInterval((Double(day) * 24 + start) * 3600),
                    end: noon.addingTimeInterval((Double(day) * 24 + end) * 3600), stage: stage)
    }

    @Test func identicalDaysScore100() async throws {
        let sleep = (0..<7).map { night($0, from: 11, to: 19) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == 100)
    }

    /// Phillips et al. 2017: 200 × P − 100. Alternating 23:00–07:00 and 01:00–09:00 nights differ in 4 of every
    /// 24 hours, so P = 20/24 and the index is 200 × 20/24 − 100 ≈ 66.7.
    @Test func twoHourShiftEveryOtherNightMatchesTheFormula() async throws {
        let sleep = (0..<7).map { $0.isMultiple(of: 2) ? night($0, from: 11, to: 19) : night($0, from: 13, to: 21) }
        let index = try #require(SleepConsistency.index(sleep: sleep, start: noon))
        #expect(abs(index - (200 * 20 / 24 - 100)) < 0.01)
    }

    /// Random states agree half the time: 200 × 0.5 − 100 = 0. Sleeping exactly the opposite half of each
    /// consecutive day gives −100.
    @Test func oppositeDaysScoreMinus100() async throws {
        let sleep = (0..<7).map { $0.isMultiple(of: 2) ? night($0, from: 0, to: 12) : night($0, from: 12, to: 24) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == -100)
    }

    @Test func daysWithoutARecordAreLeftOutAndTooFewGiveNothing() async throws {
        let missingOne = (0..<7).filter { $0 != 3 }.map { night($0, from: 11, to: 19) }
        #expect(try #require(SleepConsistency.index(sleep: missingOne, start: noon)) == 100, "Pairs with day 3 are skipped")
        let fourDays = (0..<4).map { night($0, from: 11, to: 19) }
        #expect(SleepConsistency.index(sleep: fourDays, start: noon) == nil)
    }

    @Test func awakeInBedCountsAsAwake() async throws {
        var sleep = (0..<7).map { night($0, from: 11, to: 19) }
        sleep.append(night(3, from: 14, to: 16, stage: .awake))
        // Day 3 is still asleep 01:00–03:00 in its core period, so the awake entry changes nothing.
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: noon)) == 100)
    }

    /// UK Biobank (Windred et al. 2024): median 81.0, lower quartile 73.8.
    @Test func ratedAgainstUKBiobankAdults() {
        #expect(SleepConsistency.rating(81) == .good)
        #expect(SleepConsistency.rating(80.9) == .fair)
        #expect(SleepConsistency.rating(73.8) == .fair)
        #expect(SleepConsistency.rating(73.7) == .poor)
    }

    @Test func cardShowsTheIndexAndAWeek() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepConsistency)
        #expect(snapshot.value != nil && snapshot.value != "Calibrating")
        #expect(snapshot.rating != nil)
        guard case .bars(let days, 100, _) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(days.count == 7)
    }
}

@MainActor
struct HealthAgeTests {
    /// Exercise per week comes from the days with data, not all 30: 30 minutes on each worn day is 210 a week (#173).
    @Test func exerciseCountsOnlyDaysWithData() async throws {
        let inputs = try await SnapshotBuilder(source: SparseExerciseSource()).healthAgeInputs(age: 40, count: 1)
        #expect(inputs.last?.input.exerciseMinutesPerWeek == 210)
    }

    /// Apple Health has no exercise samples on a worn day without exercise; it counts as 0, so 30 minutes every
    /// third day is 70 a week, not 210 (#235).
    @Test func wornDaysWithoutExerciseCountAsZero() async throws {
        let inputs = try await SnapshotBuilder(source: SparseExerciseSource(wornEveryDay: true)).healthAgeInputs(age: 40, count: 1)
        #expect(inputs.last?.input.exerciseMinutesPerWeek == 70)
    }

    /// A resting heart rate or a stand hour shows the watch was worn; steps don't, and 0 stand hours (Apple Health
    /// fills them for unworn days) don't either (#173, #235).
    @Test func exerciseDaysFillOnlyWornDays() {
        let days = (0..<5).map { Date(timeIntervalSince1970: Double($0) * 86_400) }
        let exercise = [DayValue(day: days[0], value: 25)] + days.dropFirst().map { DayValue(day: $0, value: nil) }
        let resting = days.map { DayValue(day: $0, value: $0 == days[1] ? 55 : nil) }
        let stand = days.map { DayValue(day: $0, value: $0 == days[2] ? 3 : $0 == days[3] ? 0 : nil) }
        let filled = HealthAge.exerciseDays(exercise, restingHeartRate: resting, standHours: stand)
        #expect(filled == [
            DayValue(day: days[0], value: 25), DayValue(day: days[1], value: 0), DayValue(day: days[2], value: 0),
            DayValue(day: days[3], value: nil), DayValue(day: days[4], value: nil),
        ])
    }

    /// While today is under way, its near-empty steps and exercise are left out and the window ends yesterday;
    /// a finished past day still counts its own totals (#240).
    @Test func todaysUnfinishedTotalsAreLeftOut() async throws {
        let morning = try await SnapshotBuilder(source: MorningSource()).healthAgeInputs(age: 40, count: 1)
        #expect(morning.last?.input.dailySteps == 8_000)
        #expect(morning.last?.input.exerciseMinutesPerWeek == 210)

        var past = SnapshotBuilder(source: MorningSource())
        past.now = Calendar.current.date(byAdding: .day, value: -3, to: .now)!
        let finished = try await past.healthAgeInputs(age: 40, count: 1)
        let steps: Double = 29 * 8_000 + 100, minutes: Double = 29 * 30 + 1
        #expect(finished.last?.input.dailySteps == steps / 30)
        #expect(finished.last?.input.exerciseMinutesPerWeek == minutes / 30 * 7)
    }

    @Test func fitHabitsLowerHealthAge() async throws {
        let fit = HealthAge.Input(age: 40, sex: .male, sleepHours: 7.5, dailySteps: 11_000, restingHeartRate: 50,
                                  vo2Max: 50, exerciseMinutesPerWeek: 250)
        let unfit = HealthAge.Input(age: 40, sex: .male, sleepHours: 5.5, dailySteps: 3_000, restingHeartRate: 75,
                                    vo2Max: 30, exerciseMinutesPerWeek: 20)
        #expect(try #require(HealthAge.age(fit)) < 35)
        #expect(try #require(HealthAge.age(unfit)) > 50)
    }

    /// A typical adult who meets the guidelines is their own age.
    @Test func typicalAdultIsTheirOwnAge() async throws {
        let typical = HealthAge.Input(age: 45, sex: .female, sleepHours: 7.5, dailySteps: 7_803, restingHeartRate: 71,
                                      vo2Max: 26.7, exerciseMinutesPerWeek: 150)
        #expect(abs(try #require(HealthAge.age(typical)) - 45) < 0.001)
    }

    /// FRIEND registry medians: a 45-year-old woman at 26.7 is average, while a man at 26.7 is 11.1 below his.
    @Test func vo2MaxIsComparedWithTheNormForAgeAndSex() async throws {
        func vo2Years(_ sex: BiologicalSex?) -> Double? {
            HealthAge.impacts(HealthAge.Input(age: 45, sex: sex, vo2Max: 26.7)).first { $0.name == "VO₂ Max" }?.years
        }
        #expect(vo2Years(.female) == 0)
        #expect(try #require(vo2Years(.male)) > 4)
        #expect(vo2Years(nil) == nil, "Without sex there is no norm to compare with")
        #expect(HealthAge.expectedVO2Max(age: 18, sex: .male) == 48.0)
        #expect(HealthAge.expectedVO2Max(age: 85, sex: .female) == 18.3)
    }

    @Test func needsThreeInputs() {
        #expect(HealthAge.age(HealthAge.Input(age: 40, dailySteps: 8_000, restingHeartRate: 60)) == nil)
    }
}

@MainActor
struct RacePredictorTests {
    /// Jack Daniels' published VDOT tables: VDOT 50 runs 5K in 19:57 and a marathon in 3:10:49.
    @Test func matchesDanielsTables() throws {
        let fiveK = try #require(RacePredictor.time(meters: 5_000, vo2Max: 50))
        let marathon = try #require(RacePredictor.time(meters: 42_195, vo2Max: 50))
        #expect(abs(fiveK - (19 * 60 + 57)) < 5)
        #expect(abs(marathon - (3 * 3600 + 10 * 60 + 49)) < 30)
    }

    @Test func formatsRaceTimes() {
        #expect(SnapshotBuilder.raceTime(19 * 60 + 57) == "19:57")
        #expect(SnapshotBuilder.raceTime(3 * 3600 + 10 * 60 + 49) == "3:10:49")
    }
}

@MainActor
struct HealthProfileTests {
    @Test func maxHeartRateComesFromAgeWhenKnown() async throws {
        let profile = try await HealthProfile.load(from: RecordedMaxSource(highest: 170))
        #expect(profile.age == 35)
        #expect(profile.maxHeartRate == 183.5)
        #expect(profile.maxHeartRateSource == .age)
        #expect(profile.restingHeartRate != nil)
    }

    /// Sample data's 184 is above 208 − 0.7 × 35 = 183.5, so it raises the maximum (#241).
    @Test func higherRecordedMaxHeartRateIsUsed() async throws {
        let profile = try await HealthProfile.load(from: SampleDataSource())
        #expect(profile.maxHeartRate == 184)
        #expect(profile.maxHeartRateSource == .highestRecorded)
    }
}

/// Sample data (age 35) with a given highest recorded heart rate.
private struct RecordedMaxSource: HealthDataSource {
    let base = SampleDataSource()
    let highest: Double?
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { highest }
}

@MainActor
struct DayRatingTests {
    @Test func goalMetricsUseSeventyPercentForYellow() {
        #expect(DayRatings.goal(10_000, goal: 10_000) == .good)
        #expect(DayRatings.goal(7_000, goal: 10_000) == .fair)
        #expect(DayRatings.goal(6_999, goal: 10_000) == .poor)
    }

    /// Normal 48–72 (half-width 12): slightly below means less than 6 under the range.
    @Test func higherIsBetterOnlyPenalizesLowValues() {
        #expect(DayRatings.range(90, normal: 48...72, higherIsBetter: true) == .good)
        #expect(DayRatings.range(44, normal: 48...72, higherIsBetter: true) == .fair)
        #expect(DayRatings.range(41, normal: 48...72, higherIsBetter: true) == .poor)
    }

    @Test func lowerIsBetterOnlyPenalizesHighValues() {
        #expect(DayRatings.range(40, normal: 49...55, higherIsBetter: false) == .good)
        #expect(DayRatings.range(56, normal: 49...55, higherIsBetter: false) == .fair)
        #expect(DayRatings.range(57, normal: 49...55, higherIsBetter: false) == .poor)
    }

    @Test func healthStatusCountsVitalsOutOfRange() {
        #expect(DayRatings.healthStatus(outOfRange: 0) == .good)
        #expect(DayRatings.healthStatus(outOfRange: 1) == .fair)
        #expect(DayRatings.healthStatus(outOfRange: 2) == .poor)
    }

    @Test func vitalTilesRateBothDirections() {
        let normal = 49.0...55.0  // slightly off means less than 1.5 outside
        #expect(DayRatings.vital(52, normal: normal) == .good)
        #expect(DayRatings.vital(48, normal: normal) == .fair)
        #expect(DayRatings.vital(56, normal: normal) == .fair)
        #expect(DayRatings.vital(47, normal: normal) == .poor)
        #expect(DayRatings.vital(57, normal: normal) == .poor)
    }

    @Test func daysStayUnratedWhileCalibrating() {
        let start = Calendar.current.startOfDay(for: .now)
        let series = (0..<10).map { DayValue(day: start.addingTimeInterval(Double($0) * 86_400), value: 54) }
        let ratings = DayRatings.rateVital(series, metric: .restingHeartRate, higherIsBetter: false, baselineDays: 30)
        #expect(ratings[series[6].day] == nil)
        #expect(ratings[series[7].day] == .good)
        #expect(ratings.count == 3)
    }
}

@MainActor
/// Records the intervals its highest heart rate is asked for.
private final class HighestHeartRateSource: LiveHealthSource {
    let id = HealthSourceID.appleHealth
    private(set) var asked: [DateInterval] = []
    func highestHeartRate(in interval: DateInterval) async throws -> Double? {
        asked.append(interval)
        return 190
    }
}

@MainActor
struct PastDaySourceTests {
    @Test func seriesEndOnThePastDay() async throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let threeDaysAgo = calendar.date(byAdding: .day, value: -3, to: today)!
        let source = PastDaySource(base: SampleDataSource(), daysAgo: 3,
                                   dayEnd: calendar.date(byAdding: .day, value: 1, to: threeDaysAgo)!)
        let steps = try await source.daily(.steps, days: 8)
        #expect(steps.count == 8)
        #expect(steps.last?.day == threeDaysAgo)
        #expect(try await source.sleepNights(days: 8).allSatisfy { $0.wakeDay <= threeDaysAgo })
        #expect(try await source.workouts(days: 30).allSatisfy { $0.start < calendar.date(byAdding: .day, value: 1, to: threeDaysAgo)! })
    }

    /// A past day's highest heart rate is read only up to that day, so a later maximum can't change its zones (#170).
    @Test func highestHeartRateEndsOnThePastDay() async throws {
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: .now))!
        let live = HighestHeartRateSource()
        let stored = StoredHealthData(container: try ModelStores.makeInMemoryContainer(), sources: [live])
        let source = PastDaySource(base: stored, daysAgo: 3, dayEnd: dayEnd)
        #expect(try await source.highestHeartRate(days: 365) == 190)
        #expect(live.asked.last?.end == dayEnd)
        #expect(live.asked.last?.start == calendar.date(byAdding: .day, value: -365, to: dayEnd))
    }

    @Test func pastDayCardsDontSayToday() async throws {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: [CardID(kind: .steps), CardID(kind: .sleepNeed)], goals: GoalHistory())
        #expect(snapshots[.steps]?.period == "That day")
        #expect(snapshots[.sleepNeed]?.period == "That night")
    }

    @Test func pastDayCardsDontSayNowOrLastNight() async throws {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let kinds: [CardKind] = [.healthStatus, .resources, .sleepStages, .wristTemperature, .hrvStatus]
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: kinds.map { CardID(kind: $0) }, goals: GoalHistory())
        #expect(snapshots[.resources]?.period == "End of day")
        #expect(snapshots[.sleepStages]?.period == "Night before")
        for kind in kinds {
            #expect(!["Now", "Last night", "Today", "Tonight"].contains(snapshots[kind]?.period ?? ""), "\(kind)")
        }
    }
}

@MainActor
struct CalendarTypeTests {
    private let calendar = Calendar.current

    /// Switching type while a load runs shows the type switched to, whichever load finishes last (#171).
    @Test func latestLoadWins() async {
        let model = CalendarModel(source: SampleDataSource())
        let first = Task { await model.load(.recovery, goals: GoalHistory()) }
        await Task.yield()
        await model.load(.activity, goals: GoalHistory())
        await first.value
        #expect(model.loadedMetric == .activity)
    }

    @Test func savedMetricsMapToTheirType() {
        #expect(CalendarMetric(rawValue: "healthStatus") == .health)
        #expect(CalendarMetric(rawValue: "hrv") == .health)
        #expect(CalendarMetric(rawValue: "restingHeartRate") == .health)
        #expect(CalendarMetric(rawValue: "sleep") == .recovery)
        #expect(CalendarMetric(rawValue: "steps") == .activity)
        #expect(CalendarMetric(rawValue: "training") == .activity)
        #expect(CalendarMetric.allCases.allSatisfy { CalendarMetric(rawValue: $0.rawValue) == $0 })
    }

    @Test func cardsOpenTheirType() {
        #expect(CardKind.healthStatus.calendarMetric == .health)
        #expect(CardKind.wristTemperature.calendarMetric == .health)
        #expect(CardKind.recovery.calendarMetric == .recovery)
        #expect(CardKind.sleepStages.calendarMetric == .recovery)
        #expect(CardKind.steps.calendarMetric == .activity)
        #expect(CardKind.last30Days.calendarMetric == .workouts)
        #expect(CardKind.lastWorkout.calendarMetric == .workouts)
        #expect(CardKind.weeklyTraining.calendarMetric == .activity)
        for metric in CalendarMetric.allCases {
            #expect(metric.kinds.allSatisfy { $0.calendarMetric == metric }, "\(metric) sheet holds only its own cards")
        }
    }

    @Test func recoveryAndActivityRateDaysAndWorkoutsDoesnt() async {
        let model = CalendarModel(source: SampleDataSource())
        await model.load(.recovery, goals: GoalHistory())
        #expect(!model.ratings.isEmpty)
        await model.load(.activity, goals: GoalHistory())
        #expect(!model.ratings.isEmpty)
        await model.load(.workouts, goals: GoalHistory())
        #expect(model.ratings.isEmpty, "Workouts draws sports, not ratings")
        let twoSports = model.workoutDays.values.first { $0.sports.count == 2 }
        #expect(twoSports?.workouts == 2, "Sample strength days add an evening walk")
    }

    @Test func daySheetChartsEndOnTheSelectedDay() async throws {
        let day = calendar.date(byAdding: .day, value: -5, to: calendar.startOfDay(for: .now))!
        let snapshots = await CalendarModel(source: SampleDataSource()).snapshots(for: day, cards: [CardID(kind: .steps, variant: .week), CardID(kind: .recovery, variant: .week)], goals: GoalHistory())
        guard case .bars(let steps, _, _) = snapshots[.steps]?.chart else { Issue.record("Steps keeps its 7-day bars"); return }
        #expect(steps.count == 7)
        guard case .bars = snapshots[.recovery]?.chart else { Issue.record("Recovery keeps its chart"); return }
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        #expect(WeekdayLabels.symbols(count: 7, endingOn: day).last == letters[calendar.component(.weekday, from: day) - 1])
    }

    /// Stored workouts are named from their type in the current language, so a language change doesn't list a sport
    /// twice (#196).
    @Test func storedWorkoutsTakeTheCurrentLanguagesName() throws {
        let start = calendar.startOfDay(for: .now).addingTimeInterval(8 * 3600)
        let walking = try #require(WorkoutNames.rawType(symbol: "figure.walk"))
        func stored(_ id: String, name: String, symbol: String, type: Int?) -> WorkoutSummary {
            WorkoutRecord(WorkoutSummary(id: id, start: start, duration: 1800, name: name, symbol: symbol, energyKcal: nil,
                                         averageHeartRate: nil, activityType: type)).summary
        }
        let walk = String(localized: "Walk", comment: "Workout type name")

        let typed = stored("a", name: "Ходьба", symbol: "figure.walk.retired", type: walking)
        #expect(typed.name == walk && typed.symbol == "figure.walk", "The type names it, whatever symbol was saved")
        let older = stored("b", name: "Ходьба", symbol: "figure.walk", type: nil)
        #expect(older.name == walk && older.activityType == walking, "Saved before types were kept: from its symbol")
        let unknown = stored("c", name: "Kitesurf", symbol: "figure.kite", type: nil)
        #expect(unknown.name == "Kitesurf" && unknown.activityType == nil, "Neither known: its stored name")
        let workout = String(localized: "Workout", comment: "Workout type name")
        #expect(WorkoutNames.info(rawType: -1).name == workout && WorkoutNames.info(rawType: 99_999).name == workout,
                "A type Grada can't read is a generic workout")

        let day = WorkoutDay.byDay([typed, older], calendar: calendar).values.first
        #expect(day?.sports.count == 1 && day?.workouts == 2)
    }

    @Test func daySheetListsThatDaysWorkouts() async throws {
        let model = CalendarModel(source: SampleDataSource())
        await model.load(.activity, goals: GoalHistory())
        let day = try #require(model.workoutDays.first { $0.value.workouts == 2 }?.key)
        let cards = model.workoutSnapshots(for: day)
        #expect(cards.map(\.comparison) == ["Strength", "Walk"], "Earliest first")
    }
}

@MainActor
struct TrendBuilderTests {
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }

    @Test func monthHasOnePointPerDayEndingToday() async throws {
        let trend = try #require(try await TrendBuilder(source: SampleDataSource()).trend(for: .steps, period: .month))
        #expect(trend.points.count == 30)
        #expect(trend.points.last?.date == today)
        #expect(trend.average != nil)
    }

    /// Zone bands follow the card's limits and reach only as far as the plotted values (#213).
    @Test func zonesSpanTheLimitsAndTheValues() {
        let trend = Trend(style: .line, unit: "", format: .number(decimals: 0), points: [], low: 60, high: 90)
        let zones = TrendBuilder.zones([73.8, 81], [.poor, .fair, .good], trend)
        #expect(zones.map(\.range) == [60...73.8, 73.8...81, 81...90])
        #expect(zones.map(\.rating) == [.poor, .fair, .good])
        let inside = Trend(style: .line, unit: "", format: .number(decimals: 0), points: [], low: 75, high: 78)
        #expect(TrendBuilder.zones([73.8, 81], [.poor, .fair, .good], inside).map(\.range) == [73.8...73.8, 73.8...81, 81...81])
    }

    @Test func cardsRatedByFixedLimitsChartTheirZones() async throws {
        let builder = TrendBuilder(source: SampleDataSource())
        let vo2 = try #require(try await builder.trend(for: .vo2Max, period: .month))
        let bounds = VO2MaxZones.bounds(age: 35, sex: .male)
        #expect(vo2.zones.map(\.rating) == [.poor, .fair, .good])
        #expect(vo2.zones[1].range == bounds[0]...bounds[1])
        #expect(try await builder.trend(for: .racePredictor, period: .month)?.zones.count == 3)
        let recovery = try #require(try await builder.trend(for: .heartRateRecovery, period: .month))
        #expect(recovery.zones.map(\.rating) == [.fair, .good])
        #expect(recovery.zones[0].range.upperBound == HeartRateRecovery.slowCutOff)
        let consistency = try #require(try await builder.trend(for: .sleepConsistency, period: .month))
        #expect(consistency.zones.map(\.range.upperBound).prefix(2) == [SleepConsistency.populationLowerQuartile,
                                                                         SleepConsistency.populationMedian])
        if let focus = try await builder.trend(for: .loadFocus, period: .month) {
            #expect(focus.normalRange == nil)
            #expect(focus.zones.first?.range.upperBound == LoadFocus.lowTarget * 100)
            #expect(focus.zones.first?.rating == .fair)
        }
    }

    @Test func longPeriodsShowWeeklyPoints() async throws {
        let trend = try #require(try await TrendBuilder(source: SampleDataSource()).trend(for: .restingHeartRate, period: .year))
        #expect((52...54).contains(trend.points.count))
        #expect(trend.normalRange != nil)
    }

    /// A weekly total starts with the first whole week, so the period's cut-off week doesn't chart as a dip (#162).
    @Test func weeklyTotalsStartWithAWholeWeek() async throws {
        let trend = try #require(try await TrendBuilder(source: SampleDataSource()).trend(for: .lastWorkout, period: .year))
        let firstDay = calendar.date(byAdding: .day, value: -(TrendPeriod.year.days - 1), to: today)!
        #expect(try #require(trend.points.first).date >= firstDay)
    }

    @Test func pastDayTrendsEndOnThatDay() async throws {
        let day = calendar.date(byAdding: .day, value: -10, to: today)!
        let source = PastDaySource.asOf(day, base: SampleDataSource(), calendar: calendar)
        for kind in [CardKind.sleepStages, .hrv, .recovery, .weeklyTraining, .sleepNeed, .healthStatus] {
            let trend = try #require(try await TrendBuilder(source: source).trend(for: kind, period: .week), "\(kind)")
            #expect(trend.points.count == 7, "\(kind)")
            #expect(trend.points.last?.date == day, "\(kind)")
        }
    }

    /// Rated bars match the card's day colors, and weekly bars average them (#197).
    @Test func ratedTrendsColorDaysAndWeeks() async throws {
        let builder = TrendBuilder(source: SampleDataSource())
        let month = try #require(try await builder.trend(for: .recovery, period: .month))
        // Sample data is seeded from the oldest day asked for, so compare the same 30 days.
        let days = try await SnapshotBuilder(source: SampleDataSource()).recoveryDays(TrendPeriod.month.days)
        #expect(month.points.map(\.rating) == days.map { $0.result?.rating })
        #expect(month.points.contains { $0.rating != nil })
        let year = try #require(try await builder.trend(for: .recovery, period: .year))
        #expect(year.points.contains { $0.rating != nil })
        #expect(TrendBuilder.averageRating([.good, .poor]) == .fair)
        #expect(TrendBuilder.averageRating([.good, .good, .fair]) == .good)
        #expect(TrendBuilder.averageRating([.fair, .poor, .poor]) == .poor)
        #expect(TrendBuilder.averageRating([]) == nil)
    }

    /// Chosen charts draw a moving average: 7 days for daily points, an average week over 4 weeks for weekly totals
    /// (#200). Sleep debt is a line (#199).
    @Test func movingAverageOnChosenCharts() async throws {
        let builder = TrendBuilder(source: SampleDataSource())
        let steps = try #require(try await builder.trend(for: .steps, period: .month))
        #expect(steps.points.count == 30)
        // Days before the period fill the first point's window.
        #expect(steps.points.allSatisfy { $0.movingAverage != nil })
        // Today is still adding up: faint, out of the stats, and its average covers the 7 days before, like the card.
        let complete = steps.points.dropLast()
        #expect(steps.points.last?.isPartial == true)
        #expect(!complete.contains { $0.isPartial })
        #expect(steps.average == Baseline.average(complete.compactMap(\.value)))
        #expect(steps.low == complete.compactMap(\.value).min())
        #expect(steps.points.last?.movingAverage == Baseline.average(complete.suffix(7).compactMap(\.value)))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))!
        let past = TrendBuilder(source: PastDaySource.asOf(yesterday, base: SampleDataSource(), calendar: .current))
        #expect(try await past.trend(for: .steps, period: .month)?.points.contains { $0.isPartial } == false)
        #expect(Set(steps.points.compactMap(\.movingAverage)).count > 1)
        let workouts = try #require(try await builder.trend(for: .lastWorkout, period: .year))
        let weekly = try #require(workouts.points.last?.movingAverage), daily = try #require(workouts.average)
        #expect(weekly > daily)
        let debt = try #require(try await builder.trend(for: .sleepNeed, period: .month))
        #expect(debt.style == .line)
        #expect(debt.points.contains { $0.movingAverage != nil })
        #expect(!debt.points.contains { $0.isPartial })
        for kind in [CardKind.restingHeartRate, .weight, .sleepScore] {
            let trend = try await builder.trend(for: kind, period: .month)
            #expect(trend?.points.allSatisfy { $0.movingAverage == nil } != false)
        }
    }

    /// Health Status is rated like the calendar, so it follows the color-blind palette (#203).
    @Test func healthStatusCardIsRatedLikeTheCalendar() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .healthStatus)
        guard case .vitals(let statuses) = snapshot.detail else { Issue.record("\(String(describing: snapshot.detail))"); return }
        let outOfRange = statuses.filter { $0.state == .outOfRange }.count
        try #require(statuses.contains { $0.state == .inRange || $0.state == .outOfRange })
        #expect(snapshot.rating == DayRatings.healthStatus(outOfRange: outOfRange))
    }

    /// While today is under way, the Strain ratio is this morning's: the one ending yesterday (#204).
    @Test func strainRatioEndsYesterdayWhileTodayIsUnderWay() async throws {
        let days = try #require(try await SnapshotBuilder(source: SampleDataSource()).strainDays(7))
        let yesterday = try #require(days[5].ratio)
        #expect(days[6].ratio == yesterday)
    }

    /// Trends whose card covers the last 7 days plot that rolling window, so the last point is the card's (#201).
    @Test func rollingWeekTrendsMatchTheirCards() async throws {
        var builder = TrendBuilder(source: SampleDataSource())
        let today = Calendar.current.startOfDay(for: .now)
        builder.goals = GoalHistory([
            GoalEntry(metric: .intensityMinutes, value: 150, effectiveFrom: today - 7 * 86_400, reason: .learning),
            GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: today, reason: .calibrated),
        ])
        let cards = SnapshotBuilder(source: SampleDataSource())
        let week = TrendPeriod.week.days
        // Sample data is seeded from the oldest day asked for, so read the same 13 days the trend reads.
        let minutes = try await cards.intensityDays(week + 6)
        let intensity = try #require(try await builder.trend(for: .intensityMinutes, period: .week))
        #expect(intensity.style == .line)
        #expect(intensity.points.count == week)
        #expect(intensity.points.last?.value == minutes.suffix(7).compactMap(\.value).reduce(0, +))
        #expect(intensity.points.dropLast().allSatisfy { $0.isGoalLearning && $0.goal == 150 })
        #expect(intensity.points.last?.goal == 60 && intensity.points.last?.isGoalLearning == false)
        #expect(intensity.points.allSatisfy { $0.movingAverage == nil })
        let training = try #require(try await builder.trend(for: .weeklyTraining, period: .week))
        #expect(training.style == .line)
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: .now))!
        let workouts = try await SampleDataSource().workouts(days: week + 6).filter { $0.start >= weekStart }
        let trainingHours = try #require(training.points.last?.value)
        #expect(abs(trainingHours - workouts.map(\.duration).reduce(0, +) / 3600) < 1e-9)
        let mobility = try #require(try await builder.trend(for: .mobility, period: .month))
        #expect(mobility.points.count == 30)
        let speeds = try await SampleDataSource().daily(.walkingSpeed, days: 30 + 6).suffix(7).compactMap(\.value)
        let speed = try #require(mobility.points.last?.value)
        #expect(abs(speed - Mobility.speed(Baseline.average(speeds)!, usesMetric: builder.usesMetric)) < 1e-9)
        // Same weekly sampling as Intensity Minutes, without building a year of heart rate.
        let year = try #require(try await builder.trend(for: .weeklyTraining, period: .year))
        #expect(year.statsArePerPoint)
        #expect((52...54).contains(year.points.count))
    }

    /// In-range trends plot the share like the cards, and Health Status takes the calendar's colors (#202).
    @Test func inRangeTrendsPlotTheShare() async throws {
        let builder = TrendBuilder(source: SampleDataSource())
        for kind in [CardKind.recovery, .trainingReadiness, .healthStatus] {
            let trend = try #require(try await builder.trend(for: kind, period: .month))
            #expect(trend.unit == "%")
            #expect(trend.points.compactMap(\.value).allSatisfy { (0...100).contains($0) })
        }
        let health = try #require(try await builder.trend(for: .healthStatus, period: .month))
        #expect(health.points.allSatisfy { ($0.value == nil) == ($0.rating == nil) })
        #expect(TrendBuilder.share(3, of: 4) == 75)
    }

    /// Recovery Time has no trend section; Day Intensity reads in hours and minutes (#205, #208).
    @Test func detailTrendsMatchTheirCards() async throws {
        #expect(!TrendBuilder.hasTrend(.recoveryTime))
        #expect(TrendBuilder.hasTrend(.steps))
        let builder = TrendBuilder(source: SampleDataSource())
        let intensity = try #require(try await builder.trend(for: .dayIntensity, period: .week))
        guard case .hours = intensity.format else { Issue.record("Day Intensity isn't in hours and minutes"); return }
        #expect(intensity.unit.isEmpty, "\"2h 05m\" already says hours; a unit would read \"2h 05m h\"")
    }

    /// Resources charts each day's peak, colored by the card's bands, for W and M only (#198).
    @Test func resourcesTrendShowsDailyPeaks() async throws {
        let builder = TrendBuilder(source: SampleDataSource())
        let week = try #require(try await builder.trend(for: .resources, period: .week))
        #expect(week.points.count == 7)
        #expect(week.points.contains { $0.value != nil })
        for point in week.points {
            #expect(point.rating == point.value.map { Resources.rating(Int($0.rounded())) })
            if let value = point.value { #expect((0...100).contains(value)) }
        }
        #expect(try await builder.trend(for: .resources, period: .month)?.points.count == 30)
        #expect(try await builder.trend(for: .resources, period: .year) == nil)
        #expect(TrendPeriod.available(for: .resources) == [.week, .month])
        #expect(TrendPeriod.available(for: .recovery) == TrendPeriod.allCases)
    }

    @Test func everyCardWithADetailScreenHasAnExplanation() {
        for kind in CardKind.gallery + [.healthStatus] where !kind.opensCalendar {
            #expect(!kind.explanation.isEmpty)
        }
    }

    /// Cards built from other inputs, plus those that grade a reading against a reference, must say what
    /// they rest on: published sources, or a note on what Grada estimated itself.
    @Test func everyCalculatedCardCitesSourcesOrSaysItEstimates() {
        let graded: [CardKind] = [.sleepNeed, .sleepConsistency, .vo2Max, .racePredictor]
        for kind in CardKind.allCases where !kind.basedOn.isEmpty || graded.contains(kind) {
            #expect(!kind.sources.isEmpty || kind.estimateNote != nil, "\(kind)")
        }
        for source in CardKind.allCases.flatMap(\.sources) {
            if let url = source.url { #expect(url.scheme == "https", "\(source.citation)") }
        }
    }
}

struct GoalTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Monday.
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))! }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    private func history(_ entries: [GoalEntry]) -> GoalHistory { GoalHistory(entries, calendar: calendar) }

    /// The 7 days before `weekEnding` with these values; nil leaves a day out.
    private func week(ending weekEnding: Int, _ values: [Double?]) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for (index, value) in values.enumerated() { result[day(weekEnding - 7 + index)] = value }
        return result
    }

    private func steps(_ value: Double, from offset: Int, _ reason: GoalEntry.Reason = .preset) -> GoalEntry {
        GoalEntry(metric: .steps, value: value, effectiveFrom: day(offset), reason: reason)
    }

    @Test func pastDaysUseTheGoalInEffectThen() {
        let goals = history([steps(8_000, from: 0), steps(8_500, from: 7, .automatic)])
        #expect(goals.value(.steps, on: day(-1)) == 8_000, "Before the first goal, that goal")
        #expect(goals.value(.steps, on: day(3)) == 8_000)
        #expect(goals.value(.steps, on: day(7)) == 8_500)
    }

    @Test func firstAdjustmentIsTheFirstMondayAtLeastAWeekLater() {
        #expect(Goals.adjustmentDate(after: day(0), calendar: calendar) == day(7))
        #expect(Goals.adjustmentDate(after: day(2), calendar: calendar) == day(14))
    }

    @Test func editedSleepHoldsUntilTheNextAdjustmentThenFollowsSleepNeed() {
        let goals = history([GoalEntry(metric: .sleep, value: 8.5 * 3600, effectiveFrom: day(2), reason: .edit)])
        #expect(goals.value(.sleep, on: day(13)) == 8.5 * 3600)
        #expect(goals.value(.sleep, on: day(14)) == nil)
    }

    @Test func dailyGoalRisesAfterTwoStrongWeeksAndFallsAfterTwoOrFewerHits() {
        let entry = steps(8_000, from: 0)
        let strong: [Double?] = [9_000, 9_000, 9_000, 9_000, 9_000, nil, nil]
        let first = Goals.review(entry, daily: week(ending: 7, strong), today: day(7), calendar: calendar, increaseVeto: false)
        #expect(first.changes.isEmpty)
        #expect(first.latestReview == GoalReview(boundary: day(7), strongWeeks: 1))

        let daily = week(ending: 7, strong).merging(week(ending: 14, strong)) { first, _ in first }
        let up = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(up.changes == [steps(8_250, from: 14, .automatic)])
        #expect(up.latestReview == nil)
        let held = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: true)
        #expect(held.changes.isEmpty)

        let difficult = week(ending: 7, [9_000, 9_000, 1_000, 1_000, 1_000, 1_000, 1_000])
        let down = Goals.review(entry, daily: difficult, today: day(7), calendar: calendar, increaseVeto: true)
        #expect(down.changes.map(\.value) == [7_500])
    }

    @Test func dailyGoalNeedsFullCoverageToLowerAndASparseWeekBreaksTheStreak() {
        let entry = steps(8_000, from: 0)
        let strong = Array<Double?>(repeating: 9_000, count: 7)
        let sparse: [Double?] = [50_000, 1_000, 1_000, 1_000, 1_000, 1_000, nil]
        let daily = week(ending: 7, strong)
            .merging(week(ending: 14, sparse)) { first, _ in first }
            .merging(week(ending: 21, strong)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
        #expect(result.changes.isEmpty)
        #expect(result.latestReview == GoalReview(boundary: day(21), strongWeeks: 1))
    }

    @Test func editedGoalHoldsAWeekThenAdjustsFromTheUsersValue() {
        let entry = steps(10_000, from: 9, .edit)
        let daily = week(ending: 14, Array(repeating: 1_000, count: 7)).merging(week(ending: 21, Array(repeating: 1_000, count: 7))) { a, _ in a }
        #expect(Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false).latestReview == nil)
        #expect(Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
            .changes.map(\.value) == [9_500])
    }

    @Test func weeklyGoalUsesTheWeekTotal() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .preset)
        let values: [Double?] = [50, 50, 50, 50, 0, 0, 0]
        let full = week(ending: 7, values).merging(week(ending: 14, values)) { first, _ in first }
        let met = Goals.review(entry, daily: full, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(met.changes.map(\.value) == [210])
        let sparse = week(ending: 7, [50, 50, 50, 50, nil, nil, nil])
        #expect(Goals.review(entry, daily: sparse, today: day(7), calendar: calendar, increaseVeto: false)
            .latestReview?.strongWeeks == 0)
    }

    /// A week with too few measured days doesn't lower a weekly goal; it could be missing data (#157).
    @Test func weeklyGoalIsNotLoweredFromAFewDays() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .preset)
        let daily = week(ending: 7, [20, nil, nil, nil, nil, nil, nil])
        #expect(Goals.review(entry, daily: daily, today: day(7), calendar: calendar, increaseVeto: false).changes.isEmpty)
    }

    @Test func weeklyGoalHoldsAtSeventyPercentThenEasesEachDifficultWeek() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 200, effectiveFrom: day(0), reason: .edit)
        let difficult: [Double?] = [100, 0, 0, 0, 0, 0, 0]
        let daily = week(ending: 7, [140, 0, 0, 0, 0, 0, 0])
            .merging(week(ending: 14, difficult)) { first, _ in first }
            .merging(week(ending: 21, difficult)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(21), calendar: calendar, increaseVeto: false)
        #expect(result.changes.map(\.effectiveFrom) == [day(14), day(21)])
        #expect(result.changes.map(\.value) == [190, 180])
    }

    @Test func personalIntensityGoalCanDropBelowGuidance() {
        let entry = GoalEntry(metric: .intensityMinutes, value: 60, effectiveFrom: day(0), reason: .preset)
        let daily = week(ending: 7, [0, 0, 0, 0, 0, 0, 0])
        #expect(Goals.review(entry, daily: daily, today: day(7), calendar: calendar, increaseVeto: false)
            .changes.map(\.value) == [55])
        #expect(GoalMetric.intensityMinutes.optionalGuidance == 150)
        #expect(GoalMetric.intensityMinutes.rounded(60) == 60)
    }

    @Test func workoutGoalHoldsWhenAnIncrementWouldBeTooLarge() {
        let entry = GoalEntry(metric: .workouts, value: 2, effectiveFrom: day(0), reason: .preset)
        let strong: [Double?] = [1, 1, 1, 0, 0, 0, 0]
        let daily = week(ending: 7, strong).merging(week(ending: 14, strong)) { first, _ in first }
        let result = Goals.review(entry, daily: daily, today: day(14), calendar: calendar, increaseVeto: false)
        #expect(result.changes.isEmpty)
        #expect(result.latestReview?.strongWeeks == 2)
    }

    @Test func missedMondaysAreCaughtUpButOnlyTheLastFour() {
        var daily: [Date: Double] = [:]
        for offset in 0..<70 { daily[day(offset)] = 0 }
        let result = Goals.review(steps(8_000, from: 0), daily: daily, today: day(70), calendar: calendar, increaseVeto: false)
        #expect(result.changes.map(\.effectiveFrom) == [42, 49, 56, 63, 70].map(day))
    }
}

struct GoalCardTests {
    @Test func goalMetricsCompareWithTheGoalAndShowProgress() async throws {
        var builder = SnapshotBuilder(source: SampleDataSource())
        let today = Calendar.current.startOfDay(for: .now)
        builder.goals = GoalHistory([GoalEntry(metric: .steps, value: 1_000_000, effectiveFrom: today, reason: .edit)])
        let snapshot = try await builder.snapshot(for: .steps)
        let goalText = 1_000_000.0.formatted(.number.precision(.fractionLength(0)))
        #expect(snapshot.comparison?.hasSuffix("to go · goal \(goalText)") == true, "\(snapshot.comparison ?? "")")
        guard case .progress(_, let goal, _) = snapshot.chart else {
            Issue.record("Expected a progress bar")
            return
        }
        #expect(goal == 1_000_000)
    }

    @Test func sleepComparesWithItsGoal() async throws {
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .sleepDuration)
        #expect(snapshot.comparison?.hasSuffix("goal") == true, "\(snapshot.comparison ?? "")")
    }
}

@MainActor
struct JournalTests {
    private let context: ModelContext
    private let store: JournalStore
    private let today = Calendar.current.startOfDay(for: .now)

    init() throws {
        let container = try ModelContainer(for: JournalEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        store = JournalStore(context: context)
    }

    @Test func togglingMarksAndUnmarksATag() {
        store.toggle(.illness, on: today)
        #expect(store.entries(on: today)[.illness] != nil)
        store.toggle(.illness, on: today)
        #expect(store.entries(on: today).isEmpty)
    }

    @Test func amountTagsStartAtTheirInitialAmountAndCanChange() {
        store.toggle(.alcohol, on: today)
        #expect(store.entries(on: today)[.alcohol]?.amount == 1)
        store.setAmount(3, for: .alcohol, on: today)
        #expect(store.entries(on: today)[.alcohol]?.amount == 3)
        #expect(JournalTag.alcohol.label(amount: 3) == "Alcohol · 3 drinks")
        #expect(JournalTag.illness.label(amount: nil) == "Illness")
    }

    @Test func entriesOfRemovedTagsAreIgnoredButKept() throws {
        let removed = JournalEntry(day: today, tag: .meditation, amount: nil)
        removed.tagRawValue = "stress"
        context.insert(removed)
        try context.save()
        #expect(store.entries(on: today).isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<JournalEntry>()) == 1)
    }

    @Test func tagsBelongToTheirOwnDay() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        store.toggle(.caffeine, on: yesterday)
        #expect(store.entries(on: today).isEmpty)
        #expect(store.entries(on: yesterday)[.caffeine] != nil)
    }

    @Test func duplicateEntriesFromSyncAreMerged() throws {
        context.insert(JournalEntry(day: today, tag: .meditation, amount: nil))
        context.insert(JournalEntry(day: today, tag: .meditation, amount: nil))
        try context.save()
        #expect(store.entries(on: today).count == 1)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<JournalEntry>()) == 1)
    }
}

struct WorkoutDetailTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ values: [Double]) -> [TimedValue] {
        values.enumerated().map { TimedValue(date: start.addingTimeInterval(Double($0.offset) * 60), value: $0.element) }
    }

    @Test func zonesFollowShareOfMaxHeartRate() {
        #expect(HeartRateZones.zone(90, maxHeartRate: 200) == nil)
        #expect(HeartRateZones.zone(100, maxHeartRate: 200) == 1)
        #expect(HeartRateZones.zone(150, maxHeartRate: 200) == 3)
        #expect(HeartRateZones.zone(199, maxHeartRate: 200) == 5)
    }

    @Test func timeInZonesCountsUntilTheNextReadingAndCapsGaps() {
        // 1 minute in zone 3, then a reading in zone 5 followed by a 20-minute gap to the end.
        let readings = minutes([150, 185])
        let seconds = HeartRateZones.time(readings, end: start.addingTimeInterval(21 * 60), maxHeartRate: 200)
        #expect(seconds == [0, 0, 60, 0, HeartRateZones.maxGap])
    }

    @Test func trainingLoadSplitsByZone() {
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: [0, 0, 0, 0, 0]) == 0)
        #expect(TrainingLoad.edwardsTRIMPByZone(timeInZones: [600, 0, 1200, 0, 300]) == [10, 0, 60, 0, 25])
    }

    @Test func splitsInterpolateEachKilometer() {
        // 250 m a minute for 9 minutes: two full kilometers in 4 minutes each, then 250 m.
        let track = (1...9).map { TimedValue(date: start.addingTimeInterval(Double($0) * 60), value: Double($0) * 250) }
        let splits = Splits.make(track: track, heartRate: minutes(Array(repeating: 140, count: 10)), start: start)
        #expect(splits.map(\.meters) == [1000, 1000, 250])
        #expect(splits.map(\.duration) == [240, 240, 60])
        #expect(splits.first?.averageHeartRate == 140)
    }

    @Test func shortLastStretchIsDropped() {
        let track = [TimedValue(date: start.addingTimeInterval(300), value: 1050)]
        #expect(Splits.make(track: track, heartRate: [], start: start).map(\.meters) == [1000])
    }

    @Test func sampleRunHasEverySection() async throws {
        let run = try #require(try await SampleDataSource().workouts(days: 7).first { $0.name == "Run" })
        let detail = try await SampleDataSource().workoutDetail(run)
        #expect(detail.heartRate.count > 30)
        #expect((detail.distance ?? 0) > 5000)
        #expect(detail.route.count > 1)
        #expect(Splits.make(track: detail.distanceTrack, heartRate: detail.heartRate, start: run.start).count > 4)
    }

    @Test func swimsSplitAndPacePer100() {
        let metric = DistanceUnits(symbol: "figure.pool.swim", isUS: false)
        #expect(metric.splitMeters == 100)
        #expect(metric.splitName == "100 m")
        #expect(metric.distance(1500) == "\(1500.formatted()) m")
        #expect(metric.paceOrSpeed(meters: 1000, seconds: 1200).value == "2:00 /100m")
        #expect(metric.pace(meters: 100, seconds: 110) == "1:50")

        let us = DistanceUnits(symbol: "figure.pool.swim", isUS: true)
        #expect(us.splitName == "100 yd")
        #expect(us.distance(914.4) == "\(1000.formatted()) yd")
        #expect(us.paceOrSpeed(meters: 914.4, seconds: 1200).value == "2:00 /100yd")
    }

    @Test func runsSplitPerKilometerOrMile() {
        #expect(DistanceUnits(symbol: "figure.run", isUS: false).paceOrSpeed(meters: 5000, seconds: 1500).value == "5:00 /km")
        #expect(DistanceUnits(symbol: "figure.run", isUS: true).splitMeters == 1_609.344)
    }
}

/// Calculations checked against the numbers published in the papers and tables they come from.
struct PublishedReferenceTests {
    /// Tanaka, Monahan & Seals 2001 (JACC 37:153): 208 − 0.7 × age; the paper's example is 166 bpm at 60.
    /// Cross-checked with maximal treadmill tests in the FRIEND registry (Kaminsky et al. 2015, Mayo Clin Proc
    /// 90:1515, Table 2): the prediction at each decade's midpoint is within one SD of the measured mean.
    @Test func maxHeartRateMatchesTanakaAndMeasuredFRIENDValues() throws {
        #expect(Resources.maxHeartRate(age: 60, highestRecorded: nil) == 166)
        // Decade → measured HRmax mean and SD for men, then women.
        let measured: [(age: Int, men: (Double, Double), women: (Double, Double))] = [
            (25, (190, 11), (189, 12)), (35, (185, 11), (184, 11)), (45, (176, 14), (176, 14)),
            (55, (168, 14), (167, 15)), (65, (158, 17), (157, 17)), (75, (147, 20), (147, 21)),
        ]
        for decade in measured {
            let predicted = try #require(Resources.maxHeartRate(age: decade.age, highestRecorded: nil))
            #expect(abs(predicted - decade.men.0) <= decade.men.1, "Men at \(decade.age)")
            #expect(abs(predicted - decade.women.0) <= decade.women.1, "Women at \(decade.age)")
        }
    }

    /// FRIEND registry 50th percentiles of measured treadmill VO₂ max (Kaminsky et al. 2015, Table 3).
    @Test func vo2MaxNormIsTheFRIENDMedian() {
        let men = [48.0, 42.4, 37.8, 32.6, 28.2, 24.4]
        let women = [37.6, 30.2, 26.7, 23.4, 20.0, 18.3]
        for (index, age) in [25, 35, 45, 55, 65, 75].enumerated() {
            #expect(HealthAge.expectedVO2Max(age: age, sex: .male) == men[index], "Men at \(age)")
            #expect(HealthAge.expectedVO2Max(age: age, sex: .female) == women[index], "Women at \(age)")
        }
    }

    /// Between decade midpoints the median is interpolated, with the ends held flat, so it doesn't drop on a
    /// decade birthday.
    @Test func vo2MaxNormChangesSmoothlyWithAge() async throws {
        for sex in [BiologicalSex.male, .female] {
            let twenties = HealthAge.expectedVO2Max(age: 25, sex: sex)
            let thirties = HealthAge.expectedVO2Max(age: 35, sex: sex)
            let seventies = HealthAge.expectedVO2Max(age: 75, sex: sex)
            #expect(HealthAge.expectedVO2Max(age: 18, sex: sex) == twenties)
            #expect(HealthAge.expectedVO2Max(age: 85, sex: sex) == seventies)
            #expect(abs(HealthAge.expectedVO2Max(age: 30, sex: sex) - (twenties + thirties) / 2) < 1e-9)
            for age in 18..<90 {
                func vo2Years(_ age: Int) throws -> Double {
                    let input = HealthAge.Input(age: age, sex: sex, vo2Max: 35)
                    return try #require(HealthAge.impacts(input).first { $0.name == "VO₂ Max" }?.years)
                }
                let step = try vo2Years(age + 1) - vo2Years(age)
                #expect(abs(step) < 0.5, "\(sex) from \(age) to \(age + 1)")
            }
        }
    }

    /// Gompertz: adult mortality doubles about every 8 years (Finch et al. 1990), so a risk ratio of 2 is 8 years.
    @Test func riskRatiosTurnIntoYearsByTheMortalityDoublingTime() {
        #expect(HealthAge.years(riskRatio: 2) == 8)
        #expect(HealthAge.years(riskRatio: 1) == 0)
        #expect(HealthAge.years(riskRatio: 0.5) == -8)
    }

    /// Kodama et al. 2009: RR 0.87 per MET (3.5 ml/kg·min). Zhang et al. 2016: RR 1.09 per 10 bpm. Both against
    /// the norm for age and sex (FRIEND median VO₂ max, NHANES median resting pulse).
    @Test func healthAgeFitnessFollowsKodamaAndZhang() throws {
        func years(_ input: HealthAge.Input, _ name: String) -> Double? {
            HealthAge.impacts(input).first { $0.name == name }?.years
        }
        let fitter = try #require(years(HealthAge.Input(age: 35, sex: .male, vo2Max: 42.4 + 3.5), "VO₂ Max"))
        #expect(abs(fitter - 8 * log2(0.87)) < 1e-9)
        #expect(HealthAge.expectedRestingHeartRate(age: 35, sex: .male) == 69)
        #expect(HealthAge.expectedRestingHeartRate(age: 65, sex: .female) == 70)
        let faster = try #require(years(HealthAge.Input(age: 35, sex: .male, restingHeartRate: 79), "Resting HR"))
        #expect(abs(faster - 8 * log2(1.09)) < 1e-9)
    }

    /// Paluch et al. 2022: quartile medians 3553, 5801, 7842 and 10 901 steps, HRs 1, 0.60, 0.55 and 0.47.
    @Test func stepsRiskFollowsPaluchQuartiles() {
        #expect(HealthAge.stepsRisk(3_553) == 1)
        #expect(abs(HealthAge.stepsRisk(5_801) - 0.60) < 1e-9)
        #expect(abs(HealthAge.stepsRisk(7_842) - 0.55) < 1e-9)
        #expect(abs(HealthAge.stepsRisk(10_901) - 0.47) < 1e-9)
        #expect(HealthAge.stepsRisk(1_000) == 1, "Flat below the lowest median")
        #expect(HealthAge.stepsRisk(20_000) == 0.47, "Flat above the highest median")
        let between = HealthAge.stepsRisk((5_801 + 7_842) / 2)
        #expect(between < 0.60 && between > 0.55)
    }

    /// Cappuccio et al. 2010: short sleep RR 1.12, long sleep RR 1.30. Nothing inside Sleep Need's range; the
    /// log-risk ramps over the hour past each end.
    @Test func sleepRiskFollowsCappuccio() {
        for hours in [7.0, 8.0, 8.25, 9.0] {
            #expect(HealthAge.sleepRisk(hours, age: 40) == 1, "\(hours) hours")
        }
        #expect(abs(HealthAge.sleepRisk(6.5, age: 40) - 1.12.squareRoot()) < 1e-9, "Halfway in log-risk")
        #expect(abs(HealthAge.sleepRisk(6, age: 40) - 1.12) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(5, age: 40) - 1.12) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(9.5, age: 40) - 1.30.squareRoot()) < 1e-9, "Halfway in log-risk")
        #expect(abs(HealthAge.sleepRisk(10, age: 40) - 1.30) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(11, age: 40) - 1.30) < 1e-9)
    }

    /// From 65 the range tops out at 8 hours, so the long-sleep ramp runs 8 to 9.
    @Test func sleepRiskLongRampFollowsAge() {
        #expect(HealthAge.sleepRisk(8, age: 70) == 1)
        #expect(abs(HealthAge.sleepRisk(8.5, age: 70) - 1.30.squareRoot()) < 1e-9)
        #expect(abs(HealthAge.sleepRisk(9, age: 70) - 1.30) < 1e-9)
    }

    /// A minute across either end of the range barely moves the risk.
    @Test func sleepRiskHasNoStep() {
        #expect(abs(HealthAge.sleepRisk(6.99, age: 40) - HealthAge.sleepRisk(7, age: 40)) < 0.002)
        #expect(abs(HealthAge.sleepRisk(9.01, age: 40) - HealthAge.sleepRisk(9, age: 40)) < 0.003)
    }

    /// Arem et al. 2015, with each category's HR at its middle and the log-risk interpolated between them (#251):
    /// 150 minutes sits halfway between 75 (0.80) and 225 (0.69), so the guideline's risk is √(0.80 × 0.69).
    @Test func exerciseRiskFollowsArem() {
        let guideline = (0.80 * 0.69).squareRoot()
        #expect(abs(HealthAge.exerciseRisk(0) - 1 / guideline) < 1e-9)
        #expect(abs(HealthAge.exerciseRisk(100) - 0.80 * pow(0.69 / 0.80, 25.0 / 150) / guideline) < 1e-9)
        #expect(HealthAge.exerciseRisk(150) == 1)
        #expect(abs(HealthAge.exerciseRisk(299) - 0.69 * pow(0.63 / 0.69, 74.0 / 150) / guideline) < 1e-9)
        #expect(abs(HealthAge.exerciseRisk(400) - 0.63 * pow(0.61 / 0.63, 25.0 / 600) / guideline) < 1e-9)
    }

    /// FRIEND registry (Kaminsky et al. 2015, Table 3): the 25th, 50th, 75th and 90th percentiles of measured
    /// treadmill VO₂ max start Fair, Good, Excellent and Superior, for each decade from 20–29 to 70–79.
    @Test func vo2MaxZonesMatchFRIENDTable3() {
        let men: [[Double]] = [
            [40.1, 48.0, 55.2, 61.8], [35.9, 42.4, 49.2, 56.5], [31.9, 37.8, 45.0, 52.1],
            [27.1, 32.6, 39.7, 45.6], [23.7, 28.2, 34.5, 40.3], [20.4, 24.4, 30.4, 36.6],
        ]
        let women: [[Double]] = [
            [30.5, 37.6, 44.7, 51.3], [25.3, 30.2, 36.1, 41.4], [22.1, 26.7, 32.4, 38.4],
            [19.9, 23.4, 27.6, 32.0], [17.2, 20.0, 23.8, 27.0], [15.6, 18.3, 20.8, 23.1],
        ]
        for (index, age) in [25, 35, 45, 55, 65, 75].enumerated() {
            #expect(VO2MaxZones.bounds(age: age, sex: .male) == men[index], "Men at \(age)")
            #expect(VO2MaxZones.bounds(age: age, sex: .female) == women[index], "Women at \(age)")
        }
    }

    /// Daniels & Gilbert (1979) equivalent race times for VDOT 30–70 (5K, 10K, half marathon, marathon), as the
    /// published equations give them in VDOT calculators. The printed tables in Daniels' Running Formula round
    /// a few seconds differently (`matchesDanielsTables` checks those).
    @Test func raceTimesMatchTheDanielsTable() throws {
        let table: [(vdot: Double, times: [TimeInterval])] = [
            (30, [30 * 60 + 41, 3600 + 3 * 60 + 49, 2 * 3600 + 21 * 60 + 17, 4 * 3600 + 49 * 60 + 49]),
            (40, [24 * 60 + 6, 50 * 60 + 1, 3600 + 50 * 60 + 54, 3 * 3600 + 49 * 60 + 37]),
            (50, [19 * 60 + 56, 41 * 60 + 20, 3600 + 31 * 60 + 31, 3 * 3600 + 10 * 60 + 40]),
            (60, [17 * 60 + 3, 35 * 60 + 22, 3600 + 18 * 60 + 9, 2 * 3600 + 43 * 60 + 22]),
            (70, [14 * 60 + 56, 31 * 60 + 1, 3600 + 8 * 60 + 23, 2 * 3600 + 23 * 60 + 13]),
        ]
        for row in table {
            for (distance, published) in zip(RacePredictor.distances, row.times) {
                let time = try #require(RacePredictor.time(meters: distance.meters, vo2Max: row.vdot))
                #expect(abs(time - published) <= 1, "VDOT \(row.vdot) \(distance.name)")
            }
        }
    }

    /// Edwards (1993): zones at 50, 60, 70, 80 and 90% of max heart rate, weighted 1–5.
    @Test func zonesAndTRIMPFollowEdwards() {
        #expect(HeartRateZones.zone(99.9, maxHeartRate: 200) == nil)
        for (zone, share) in [0.5, 0.6, 0.7, 0.8, 0.9].enumerated() {
            #expect(HeartRateZones.zone(200 * share, maxHeartRate: 200) == zone + 1)
        }
        // 10 minutes in each zone: 10 × (1 + 2 + 3 + 4 + 5).
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: Array(repeating: 600, count: 5)) == 150)
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: [0, 0, 45 * 60, 0, 0]) == 135)
    }

    /// ACSM (Garber et al. 2011, Table 1): very light below 30% of heart rate reserve, light 30–39%, moderate
    /// 40–59%, vigorous 60–89% (near-maximal 90%+ is folded into vigorous).
    @Test func dayIntensityBandsFollowACSM() {
        // Resting 50, max 190: reserve 140, so light from 92 bpm, moderate from 106 and vigorous from 134.
        let expected: [(Double, DayIntensity.Band)] = [
            (91.9, .veryLight), (92, .light), (105.9, .light), (106, .moderate),
            (133.9, .moderate), (134, .vigorous), (190, .vigorous),
        ]
        for (heartRate, band) in expected {
            #expect(DayIntensity.band(heartRate, restingHeartRate: 50, maxHeartRate: 190) == band, "\(heartRate) bpm")
        }
    }

    /// ACSM (Garber et al. 2011, Med Sci Sports Exerc 43:1334, Table 1): moderate is 40–59% of heart rate reserve,
    /// vigorous 60–89%. WHO 2020 (Bull et al., Br J Sports Med 54:1451): 150 minutes of moderate activity a week,
    /// or 75 of vigorous, so a vigorous minute counts as two.
    @Test func intensityMinutesFollowACSMAndWHO() {
        // Resting 50, max 190: reserve 140, so moderate from 106 bpm and vigorous from 134.
        func minutes(_ heartRate: Double, bins: Int = 1) -> Double {
            let values = (0..<bins).map { TimedValue(date: Date(timeIntervalSince1970: Double($0) * 300), value: heartRate) }
            return IntensityMinutes.total(heartRate: values, restingHeartRate: 50, maxHeartRate: 190)
        }
        #expect(minutes(105.9) == 0)
        #expect(minutes(106) == 5)
        #expect(minutes(133.9) == 5)
        #expect(minutes(134) == 10)
        // 75 vigorous minutes meet the weekly target, as do 150 moderate ones.
        #expect(minutes(150, bins: 15) == IntensityMinutes.weeklyTarget)
        #expect(minutes(120, bins: 30) == IntensityMinutes.weeklyTarget)
    }
}

struct DayIntensityTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// One reading every 5 minutes from `start`.
    private func readings(_ heartRates: [Double]) -> [TimedValue] {
        heartRates.enumerated().map { TimedValue(date: start.addingTimeInterval(Double($0.offset) * 300), value: $0.element) }
    }

    @Test func countsFiveMinutesPerReadingByBand() {
        let seconds = DayIntensity.time(heartRate: readings([60, 95, 95, 120, 150]), sleep: [], workouts: [],
                                        restingHeartRate: 50, maxHeartRate: 190)
        #expect(seconds == [.veryLight: 300, .light: 600, .moderate: 300, .vigorous: 300])
    }

    @Test func skipsSleepAndWorkoutsButNotAwakeInBed() {
        let sleep = [SleepPeriod(start: start, end: start.addingTimeInterval(600), stage: .core),
                     SleepPeriod(start: start.addingTimeInterval(600), end: start.addingTimeInterval(900), stage: .awake)]
        let workout = DateInterval(start: start.addingTimeInterval(900), duration: 600)
        let seconds = DayIntensity.time(heartRate: readings([55, 55, 60, 150, 150, 95]), sleep: sleep, workouts: [workout],
                                        restingHeartRate: 50, maxHeartRate: 190)
        #expect(seconds == [.veryLight: 300, .light: 300])
    }

    @MainActor
    @Test func cardShowsTodayAndAWeekOfBands() async throws {
        #expect(CardKind.gallery.contains(.dayIntensity))
        let snapshot = try await SnapshotBuilder(source: SampleDataSource()).snapshot(for: .dayIntensity, variant: .week)
        #expect(snapshot.value != nil)
        #expect(snapshot.comparison?.hasSuffix("very light") == true)
        guard case .intensity(let days) = snapshot.chart else { Issue.record("\(snapshot.chart)"); return }
        #expect(days.count == 7)
    }
}

/// Heart rate for Strain (#279): each day an hour at `bpm(daysAgo)` from 00:01, then rest; age 40, so max 180 bpm.
/// Tests read it at 20:00, so today's hour is always over whenever they run.
private struct StrainHistorySource: HealthDataSource {
    let base = SampleDataSource()
    /// Days ago (0 is today) to the hour's heart rate; nil leaves the day without heart rate.
    let bpm: (Int) -> Double?

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var readings: [TimedValue] = []
        var day = calendar.startOfDay(for: interval.start)
        while day <= today {
            let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            if let bpm = bpm(daysAgo) {
                let start = day.addingTimeInterval(60)
                readings.append(TimedValue(date: start, value: bpm))
                readings.append(TimedValue(date: start.addingTimeInterval(3600), value: 60))
            }
            day = calendar.dayStart(byAdding: 1, to: day)
        }
        return readings.filter { interval.contains($0.date) }
    }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { 40 }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

@MainActor
struct StrainCardTests {
    private func builder(_ source: StrainHistorySource) -> SnapshotBuilder {
        var builder = SnapshotBuilder(source: source)
        builder.now = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: .now)!
        return builder
    }

    /// A hard last week over three easy ones: the ratio ending yesterday is very high, while today's hour is easy.
    /// The ratio's red belongs to its line; today's number stays uncoloured (#279).
    @Test func highRatioColoursItsLineNotTodaysLoad() async throws {
        let source = StrainHistorySource { daysAgo in daysAgo == 0 ? 100 : (daysAgo <= 7 ? 170 : 110) }
        let snapshot = try await builder(source).snapshot(for: .strain)
        #expect(snapshot.period == "Today · so far")
        #expect(snapshot.value != nil)
        #expect(snapshot.rating == nil)
        #expect(snapshot.valueStyle(for: .strain) == .plain)
        #expect(snapshot.comparisonRating == .poor)
        #expect(snapshot.comparisonWarns(for: .strain))
        let comparison = try #require(snapshot.comparison)
        #expect(comparison.hasPrefix("7 vs 28 days to yesterday: Very high · "), "\(comparison)")
    }

    /// Fewer than 21 days with heart rate: today's load shows, and the line says what the ratio needs.
    @Test func ratioWithoutEnoughHistory() async throws {
        let source = StrainHistorySource { daysAgo in daysAgo <= 10 ? 150 : nil }
        let snapshot = try await builder(source).snapshot(for: .strain)
        #expect(snapshot.value != nil)
        #expect(snapshot.comparison == "Ratio needs 21 days")
        #expect(snapshot.comparisonRating == nil && snapshot.rating == nil)
        #expect(!snapshot.comparisonWarns(for: .strain))
    }
}

/// Vitals for Health Status (#281): `value(metric, daysAgo)` per day, 0 being last night; HRV is read per night.
private struct VitalsSource: HealthDataSource {
    let base = SampleDataSource()
    let value: (QuantityMetric, Int) -> Double?

    private func series(_ metric: QuantityMetric, days: Int) -> [DayValue] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<days).map { index in
            let daysAgo = days - 1 - index
            return DayValue(day: Calendar.current.dayStart(byAdding: -daysAgo, to: today), value: value(metric, daysAgo))
        }
    }

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { series(metric, days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        series(.hrv, days: days).map { OvernightVitals(wakeDay: $0.day, hrv: $0.value) }
    }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct HealthStatusCountTests {
    /// Resting heart rate with 30 steady nights; breathing with only 2 before last night; the rest missing.
    private func source(restingHeartRate tonight: Double = 55, breathingHistory: Int = 2) -> VitalsSource {
        VitalsSource { metric, daysAgo in
            switch metric {
            case .restingHeartRate: daysAgo == 0 ? tonight : 55
            case .respiratoryRate: daysAgo <= breathingHistory ? 14 : nil
            default: nil
            }
        }
    }

    private func healthStatus(_ source: VitalsSource) async throws -> (CardSnapshot, [VitalStatus]) {
        let snapshot = try await SnapshotBuilder(source: source).snapshot(for: .healthStatus)
        guard case .vitals(let vitals) = snapshot.detail else {
            Issue.record("\(snapshot.detail)")
            return (snapshot, [])
        }
        return (snapshot, vitals)
    }

    /// One vital evaluated, one calibrating: the total counts only the first, and the second is named apart.
    @Test func calibratingVitalIsLeftOutOfTheTotal() async throws {
        let (snapshot, vitals) = try await healthStatus(source())
        #expect(snapshot.value == "All in range")
        #expect(snapshot.comparison == "1 of 1 vitals normal · 1 calibrating")
        #expect(vitals.first { $0.name == "Resp" }?.state == .calibrating)
        #expect(vitals.filter { $0.state == .noData }.count == 3)
    }

    @Test func outOfRangeWithACalibratingVital() async throws {
        let (snapshot, _) = try await healthStatus(source(restingHeartRate: 70))
        #expect(snapshot.value == "1 vital out of range")
        #expect(snapshot.comparison == "0 of 1 vitals normal · 1 calibrating")
    }

    @Test func everyMeasuredVitalCalibrating() async throws {
        let source = VitalsSource { metric, daysAgo in metric == .respiratoryRate && daysAgo <= 2 ? 14 : nil }
        let (snapshot, _) = try await healthStatus(source)
        #expect(snapshot.value == "Calibrating")
        #expect(snapshot.comparison == "Needs 7 nights of data")
    }

    /// Missing vitals count nowhere; with every measured one evaluated there's nothing to add.
    @Test func missingVitalsAreLeftOut() async throws {
        let (snapshot, _) = try await healthStatus(source(breathingHistory: 30))
        #expect(snapshot.value == "All in range")
        #expect(snapshot.comparison == "2 of 2 vitals normal")
        let empty = try await SnapshotBuilder(source: VitalsSource { _, _ in nil }).snapshot(for: .healthStatus)
        #expect(empty.value == nil, "No vitals at all is No data, not 0 of 0")
    }
}

/// Nothing stored but, optionally, sample data's workouts.
private struct WorkoutsOnlySource: HealthDataSource {
    let base = SampleDataSource()
    var hasWorkouts = true
    var liveHeartRate: [TimedValue] = []
    var liveFails = false
    func workouts(days: Int) async throws -> [WorkoutSummary] { hasWorkouts ? try await base.workouts(days: days) : [] }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { [] }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func overnight(days: Int) async throws -> [OvernightVitals] { [] }
    func sleepNights(days: Int) async throws -> [SleepNight] { [] }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        if liveFails { throw CancellationError() }
        return liveHeartRate.filter { interval.contains($0.date) }
    }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func age() async throws -> Int? { nil }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

/// Home points to Health access and imports only while nothing has been imported (#280).
@MainActor
struct EmptyHomeTests {
    @Test func noDataUntilAnyDayIsStored() async throws {
        let empty = HomeModel(source: WorkoutsOnlySource(hasWorkouts: false))
        #expect(!empty.hasNoData, "Unknown until a reload has checked")
        await empty.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(empty.hasNoData)

        let populated = HomeModel(source: SampleDataSource())
        await populated.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!populated.hasNoData)
    }

    /// Workouts are stored apart from days; a history of only workouts isn't empty.
    @Test func workoutsAloneAreData() async throws {
        let model = HomeModel(source: WorkoutsOnlySource())
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)
    }

    /// Today's heart rate is read live and never stored: with nothing else, Home isn't empty, and the Heart Rate card
    /// shows it without the guide beside it.
    @Test func liveHeartRateAloneIsData() async throws {
        let now = Date.now
        let source = WorkoutsOnlySource(hasWorkouts: false,
                                        liveHeartRate: [TimedValue(date: now.addingTimeInterval(-600), value: 64)])
        #expect(try await !HomeModel.isEmpty(source, now: now))
        #expect(try await HomeModel.isEmpty(WorkoutsOnlySource(hasWorkouts: false), now: now))
        #expect(try await HomeModel.isEmpty(WorkoutsOnlySource(hasWorkouts: false, liveFails: true), now: now),
                "Denied access or an offline source has nothing to show")
    }

    /// A day whose only reading a later batch cleared keeps its row, but no reading: the guide shows, and leaves
    /// again once a reading is stored.
    @MainActor
    @Test func clearedReadingsAreNoData() async throws {
        let calendar = Calendar.current
        let container = try ModelStores.makeInMemoryContainer()
        let writer = HealthStoreWriter(modelContainer: container)
        let today = calendar.startOfDay(for: .now)
        func save(steps: Double?) async throws {
            var batch = HealthBatch(days: DateInterval(start: today, end: calendar.dayStart(byAdding: 1, to: today)))
            batch.daily = [.steps: [DayValue(day: today, value: steps)]]
            try await writer.save(batch, from: HealthSourceID.appleHealth, merging: false, calendar: calendar)
        }
        let model = HomeModel(source: StoredHealthData(container: container, calendar: calendar))

        try await save(steps: 4_200)
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)

        try await save(steps: nil)
        #expect(try await StoredHealthData(container: container, calendar: calendar).earliestDay() != nil, "The row stays")
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(model.hasNoData)

        try await save(steps: 300)
        await model.reload([CardID(kind: .steps)], goals: GoalHistory([]))
        #expect(!model.hasNoData)
    }
}
