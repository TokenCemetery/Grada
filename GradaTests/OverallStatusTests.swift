import Foundation
import Testing
@testable import Grada
@testable import GradaDomain

struct DayShareTests {
    /// `history` days before a day with load 64.
    private func share(_ history: [Double?]) -> Strain.DayShare? {
        Strain.dayShare(loads: history + [64], at: history.count)
    }

    @Test(arguments: [0, 1, 6]) func learnsBelowSevenDays(days: Int) {
        #expect(share(Array(repeating: 100, count: days)) == .learning(days: days))
    }

    @Test(arguments: [7, 20, 21, 28]) func comparesFromSevenDays(days: Int) {
        #expect(share(Array(repeating: 100, count: days)) == .share(0.64, days: days))
    }

    @Test func leavesOutTodayAndDaysPastTheWindow() {
        #expect(share([9_000] + Array(repeating: 100, count: 28)) == .share(0.64, days: 28))
        #expect(Strain.dayShare(loads: Array(repeating: 100, count: 7) + [250], at: 7) == .share(2.5, days: 7))
    }

    @Test func gapsAreNotZeros() {
        let gaps: [Double?] = Array(repeating: nil, count: 14) + Array(repeating: 100, count: 14)
        #expect(share(gaps) == .share(0.64, days: 14))
        // Old days don't stand in for a long break.
        #expect(share(Array(repeating: 100, count: 20) + Array(repeating: nil, count: 28)) == .learning(days: 0))
    }

    @Test func zeroAverageIsStillLearning() {
        #expect(share(Array(repeating: 0, count: 28)) == .learning(days: 28))
        #expect(Strain.DayShare.learning(days: 28).text == "Learning your average")
    }

    @Test func noHeartRateThatDayHasNoShare() {
        #expect(Strain.dayShare(loads: Array(repeating: 100, count: 28) + [nil], at: 28) == nil)
        #expect(Strain.dayShare(loads: [], at: 0) == nil)
    }

    @Test func textSaysHowSettledTheAverageIs() {
        #expect(Strain.DayShare.share(0.64, days: 21).text == "64% of your average day")
        #expect(Strain.DayShare.share(0.64, days: 20).text == "64% of your average so far")
        #expect(Strain.DayShare.learning(days: 4).text == "Learning your average: 4 of 7 days")
    }

    /// The first day asked for has all 28 days before it too.
    @Test func everyStrainDayHasAFullWindow() async throws {
        let days = try #require(try await SnapshotBuilder(source: SteadyLoadSource(age: 30)).strainDays(3))
        for day in days.dropLast() { #expect(day.share == .share(1, days: 28)) }
    }
}

struct StatusCircleTests {
    private func strain(_ share: Strain.DayShare?) -> StatusCircle {
        var snapshot = CardSnapshot(period: "Today", value: "64")
        snapshot.dayShare = share
        return StatusCircle(kind: .strain, snapshot: snapshot)
    }

    @Test func strainShowsItsShareUnrated() {
        let circle = strain(.share(0.64, days: 28))
        #expect(circle.center == .text("64%"))
        #expect(circle.fill == 0.64)
        #expect(circle.rating == nil)
        #expect(circle.spoken == "64% of your average day")
    }

    @Test func aboveAnAverageDayTheRingStaysFull() {
        let circle = strain(.share(1.8, days: 28))
        #expect(circle.center == .text("180%"))
        #expect(circle.fill == 1)
        #expect(circle.progress == 1.8, "Day Progress laps the ring")
        #expect(circle.legend == "180%")
    }

    @Test func learningLeavesTheTrackEmpty() {
        #expect(strain(.learning(days: 4)).center == .learning(progress: "4/7"))
        #expect(strain(.learning(days: 4)).fill == nil)
        #expect(strain(.learning(days: 28)).center == .learning(progress: nil))
    }

    @Test(arguments: TopCard.overallStatus.cards) func noDataIsADashNotZero(card: CardID) {
        let circle = StatusCircle(kind: card.kind, snapshot: .noData(period: "Today"))
        #expect(circle.center == .text("–"))
        #expect(circle.fill == nil)
        #expect(circle.spoken == "No data yet")
    }

    /// Day Progress has room to say why a ring is empty (#301).
    @Test func legendSaysWhyThereIsNoValue() {
        #expect(strain(.share(0.64, days: 28)).legend == "64%")
        #expect(strain(.learning(days: 4)).legend == "4 of 7 days")
        #expect(strain(.learning(days: 28)).legend == "Learning")
        #expect(strain(nil).legend == "Set up")
        #expect(StatusCircle(kind: .strain, snapshot: .noData(period: "Today")).legend == "No data")
        #expect(StatusCircle(kind: .resources, snapshot: CardSnapshot(period: "Now", value: "36", unit: "%")).legend == "36%")
        #expect(StatusCircle(kind: .sleepScore, snapshot: CardSnapshot(period: "Last night", value: "Calibrating")).legend == "Calibrating")
    }

    @Test func missingMaxHeartRateSaysWhatStrainNeeds() async throws {
        let snapshot = try await SnapshotBuilder(source: SteadyLoadSource(age: nil)).snapshot(for: .strain)
        let circle = StatusCircle(kind: .strain, snapshot: snapshot)
        #expect(circle.center == .text("–"))
        #expect(circle.spoken.contains("Needs your age or max heart rate"))
    }

    @Test func resourcesAndSleepFillToTheirValue() {
        let resources = StatusCircle(kind: .resources, snapshot: CardSnapshot(period: "Now", value: "36", unit: "%", rating: .fair))
        #expect(resources.center == .text("36%"))
        #expect(resources.fill == 0.36)
        #expect(resources.rating == .fair)
        let sleep = StatusCircle(kind: .sleepScore, snapshot: CardSnapshot(period: "Last night", value: "75", rating: .fair))
        #expect(sleep.center == .text("75"))
        let calibrating = StatusCircle(kind: .sleepScore, snapshot: CardSnapshot(period: "Last night", value: "Calibrating"))
        #expect(calibrating.center == .learning(progress: nil))
        #expect(calibrating.fill == nil)
    }
}

struct TopCardsTests {
    @Test func onlyHealthStatusShowsAtFirst() {
        #expect(TopCards.initial.shown == [.healthStatus])
    }

    @Test func cardsShowInAnyCombination() {
        var cards = TopCards.initial
        cards.toggle(.dayProgress)
        cards.toggle(.overallStatus)
        #expect(cards.shown == [.healthStatus, .overallStatus, .dayProgress])
        cards.toggle(.healthStatus)
        #expect(cards.shown == [.overallStatus, .dayProgress])
        #expect(TopCards(rawValue: cards.rawValue) == cards)
    }

    @Test func healthStatusCanGoBelowTheOthers() {
        var cards = TopCards.initial
        cards.toggle(.dayProgress)
        cards.move(from: [0], to: 3)
        #expect(cards.shown == [.dayProgress, .healthStatus])
        #expect(TopCards(rawValue: cards.rawValue) == cards)
        cards.move(from: [2], to: 0)
        #expect(cards.shown == [.healthStatus, .dayProgress])
    }

    @Test func aHiddenCardKeepsItsPlace() {
        var cards = TopCards(rawValue: "overallStatus,healthStatus,dayProgress")
        cards.toggle(.healthStatus)
        cards = TopCards(rawValue: cards.rawValue)
        cards.toggle(.healthStatus)
        #expect(cards.shown == [.overallStatus, .healthStatus, .dayProgress])
    }

    @Test func hidingEveryCardIsKept() {
        var cards = TopCards.initial
        cards.toggle(.healthStatus)
        #expect(cards.shown.isEmpty)
        #expect(TopCards(rawValue: cards.rawValue).shown.isEmpty)
    }

    @Test func unknownCardsAreLeftOut() {
        #expect(TopCards(rawValue: "future,dayProgress").shown == [.dayProgress])
    }

    @Test func summaryCardsNeedHeartRateOrSleep() async {
        #expect(await TopCards.hasSummaryData(SampleDataSource()))
        #expect(await TopCards.hasSummaryData(SparseSource(readings: [TimedValue(date: .now, value: 60)])), "Heart rate alone")
        #expect(await !TopCards.hasSummaryData(SparseSource(readings: [])), "Steps alone, as from an iPhone")
    }
}

/// The same 50 minutes at 150 bpm every morning, so each full day is an average one.
private struct SteadyLoadSource: HealthDataSource {
    let base = SampleDataSource()
    let knownAge: Int?
    init(age: Int?) { knownAge = age }

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let calendar = Calendar.current
        var readings: [TimedValue] = []
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            readings += stride(from: 0, through: 50, by: 5).map {
                TimedValue(date: day + Double($0 * 60), value: $0 < 50 ? 150 : 70)
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return readings.filter { interval.contains($0.date) }
    }
    func age() async throws -> Int? { knownAge }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] { try await base.overnight(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
}

/// Steps every day, and otherwise only the given heart rate.
private struct SparseSource: HealthDataSource {
    let readings: [TimedValue]
    let base = SampleDataSource()

    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { readings }
    func age() async throws -> Int? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        let values = try await base.daily(metric, days: days)
        return metric == .steps ? values : values.map { DayValue(day: $0.day, value: nil) }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { [] }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func overnight(days: Int) async throws -> [OvernightVitals] { [] }
    func workouts(days: Int) async throws -> [WorkoutSummary] { [] }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func biologicalSex() async throws -> BiologicalSex? { nil }
}
