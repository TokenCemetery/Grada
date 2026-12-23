import Foundation
import Testing
@testable import GradaData
@testable import GradaDomain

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
