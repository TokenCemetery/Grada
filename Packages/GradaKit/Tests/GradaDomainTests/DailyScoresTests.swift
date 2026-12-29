import Foundation
import Testing
@testable import GradaDomain

/// The same day every day, ending on `now`'s: resting heart rate 55, overnight HRV 60, 8 hours of sleep and 50 minutes
/// at 150 bpm, except where a test sets something else for the latest days.
private struct SteadySource: HealthDataSource {
    let calendar: Calendar
    let now: Date
    var restingToday: Double? = 55
    /// The last 7 nights' HRV.
    var recentHRV = 60.0
    var hasLastNightHRV = true
    /// The last 3 nights' sleep.
    var recentSleep: TimeInterval = 8 * 3600
    /// Minutes at 150 bpm on each of the last 8 days: today and the 7 the load ratio ends with.
    var recentMinutes = 50
    var periods: [SleepPeriod] = []

    /// Each of the last `count` days with how many days before `now`'s it is, oldest first.
    private func days(_ count: Int) -> [(day: Date, back: Int)] {
        let days = calendar.dayStarts(count, endingOn: now)
        return days.enumerated().map { ($0.element, days.count - 1 - $0.offset) }
    }

    func daily(_ metric: QuantityMetric, days count: Int) async throws -> [DayValue] {
        days(count).map { DayValue(day: $0.day, value: metric != .restingHeartRate ? nil : $0.back == 0 ? restingToday : 55) }
    }
    func overnight(days count: Int) async throws -> [OvernightVitals] {
        days(count).map { day, back in
            OvernightVitals(wakeDay: day, hrv: back == 0 && !hasLastNightHRV ? nil : back < 7 ? recentHRV : 60)
        }
    }
    func sleepNights(days count: Int) async throws -> [SleepNight] {
        days(count).map { SleepNight(wakeDay: $0.day, stages: [:], unspecified: $0.back < 3 ? recentSleep : 8 * 3600) }
    }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        days(calendar.days(from: interval.start, to: now) + 1).flatMap { day, back in
            let minutes = back < 8 ? recentMinutes : 50
            return stride(from: 0, through: minutes, by: 5).map {
                TimedValue(date: day + Double($0 * 60), value: $0 < minutes ? 150 : 70)
            }
        }
    }
    func age() async throws -> Int? { 30 }
    func standHours(days: Int) async throws -> [DayValue] { [] }
    func workouts(days: Int) async throws -> [WorkoutSummary] { [] }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        periods.filter { $0.end > interval.start && $0.start < interval.end }
    }
    func biologicalSex() async throws -> BiologicalSex? { nil }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
}

/// The sleep score from recorded periods, with the usual bedtime from the nights before (#344).
struct SleepScoreDaysTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Scores 15 June from nights starting `starts` minutes after their wake day's midnight, latest first.
    private func result(starts: [Double], lastNight: [SleepPeriod]? = nil) async throws -> SleepScore.Result? {
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15)))
        var source = SteadySource(calendar: calendar, now: today + 12 * 3600)
        for (back, start) in starts.enumerated() {
            let begin = calendar.dayStart(byAdding: -1 - back, to: today) + start * 60
            source.periods.append(SleepPeriod(start: begin, end: begin + 7 * 3600, stage: .core))
        }
        // Awake in bed from midnight, asleep from 01:30 to 09:30.
        source.periods += lastNight ?? [SleepPeriod(start: today, end: today + 90 * 60, stage: .awake),
                                        SleepPeriod(start: today + 90 * 60, end: today + 570 * 60, stage: .core)]
        return try await DailyScores(source: source, calendar: calendar, now: source.now, goals: GoalHistory())
            .sleepScoreDays(1).first?.result
    }

    /// Six nights from 23:30, six from 00:30 and one from 05:00: usually 00:30, so 01:30 is an hour late and costs half
    /// of the 30 points. The night before those 13 would move the median.
    @Test func bedtimeComparesWithTheThirteenNightsBefore() async throws {
        let starts = [300.0] + (0..<12).map { $0.isMultiple(of: 2) ? -30 : 30 } + [-180]
        #expect(try await result(starts: starts) == SleepScore.Result(score: 85, mainLoss: .lateBedtime))
    }

    @Test func fewNightsLeaveBedtimeOut() async throws {
        #expect(try await result(starts: [-30, -30, -30, -30, -30]) == SleepScore.Result(score: 70, mainLoss: .lateBedtime))
        #expect(try await result(starts: [-30, -30, -30, -30]) == SleepScore.Result(score: 100, mainLoss: nil))
    }

    @Test func nightWithoutStagesHasNoScore() async throws {
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15)))
        let unstaged = [SleepPeriod(start: today, end: today + 8 * 3600, stage: nil)]
        #expect(try await result(starts: Array(repeating: 0, count: 13), lastNight: unstaged) == nil)
    }
}

/// Whether the weekly review keeps goals from rising, each cause on its own (#324).
struct GoalHoldTests {
    private let calendar = Calendar.current
    private var noon: Date { calendar.startOfDay(for: .now).addingTimeInterval(12 * 3600) }

    private func scores(now: Date? = nil, _ change: (inout SteadySource) -> Void = { _ in }) -> DailyScores {
        let now = now ?? noon
        var source = SteadySource(calendar: calendar, now: now)
        change(&source)
        return DailyScores(source: source, calendar: calendar, now: now, goals: GoalHistory())
    }

    private func readiness(_ scores: DailyScores) async throws -> DayRating? {
        try await scores.readinessDays(7).last?.result?.rating
    }

    private func loadRatio(_ scores: DailyScores) async throws -> Double {
        try #require(try await scores.strainDays(1)?.last?.ratio?.value)
    }

    @Test func steadyDaysDoNotHold() async throws {
        let scores = scores()
        #expect(try await scores.bodyWarning() == nil)
        #expect(try await readiness(scores) == .good)
        #expect(abs(try await loadRatio(scores) - 1) < 0.001)
        #expect(try await !scores.shouldHoldGoalIncreases())
    }

    @Test func restingHeartRateWarningHolds() async throws {
        let scores = scores { $0.restingToday = 75 }
        guard case .restingHeartRateHigh(75, _) = try await scores.bodyWarning() else { Issue.record("No warning"); return }
        #expect(try await readiness(scores) == .good, "Only the warning holds")
        #expect(try await scores.shouldHoldGoalIncreases())
    }

    @Test func hrvWarningHolds() async throws {
        let scores = scores { $0.recentHRV = 40 }
        #expect(try await scores.bodyWarning() == .hrvLow)
        #expect(try await readiness(scores) == .fair, "Only the warning holds")
        #expect(try await scores.shouldHoldGoalIncreases())
    }

    @Test func poorReadinessHolds() async throws {
        // HRV above its baseline is unbalanced, which lowers readiness without a warning.
        let scores = scores { ($0.recentHRV, $0.recentSleep) = (80, 5 * 3600) }
        #expect(try await scores.bodyWarning() == nil)
        #expect(try await loadRatio(scores) < Strain.dangerRatio)
        #expect(try await readiness(scores) == .poor)
        #expect(try await scores.shouldHoldGoalIncreases())
    }

    @Test func highLoadRatioHolds() async throws {
        let scores = scores { $0.recentMinutes = 150 }
        #expect(try await scores.bodyWarning() == nil)
        #expect(try await readiness(scores) == .fair, "Only the ratio holds")
        #expect(try await loadRatio(scores) >= Strain.dangerRatio)
        #expect(try await scores.shouldHoldGoalIncreases())
    }

    @Test func restingHeartRateWarnsBeforeHRV() async throws {
        let scores = scores { ($0.restingToday, $0.recentHRV) = (75, 40) }
        guard case .restingHeartRateHigh = try await scores.bodyWarning() else { Issue.record("Not resting heart rate"); return }
    }

    @Test func warningsWaitForLastNight() async throws {
        let scores = scores { ($0.restingToday, $0.recentHRV, $0.hasLastNightHRV) = (nil, 40, false) }
        #expect(try await scores.bodyWarning() == nil, "The night before doesn't warn today")
    }

    @Test func pastDaysDoNotWarn() async throws {
        let yesterday = calendar.dayStart(byAdding: -1, to: noon).addingTimeInterval(12 * 3600)
        let scores = scores(now: yesterday) { ($0.restingToday, $0.recentHRV) = (75, 40) }
        #expect(try await scores.bodyWarning() == nil)
    }
}

struct DailyScoresTests {
    /// While today is under way, the Strain ratio is this morning's: the one ending yesterday (#204).
    @Test func strainRatioEndsYesterdayWhileTodayIsUnderWay() async throws {
        let days = try #require(try await DailyScores(source: SampleDataSource(), now: .now, goals: GoalHistory()).strainDays(7))
        let yesterday = try #require(days[5].ratio)
        #expect(days[6].ratio == yesterday)
    }
}
