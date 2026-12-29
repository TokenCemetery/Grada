import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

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
        let days = try await SnapshotBuilder(source: SampleDataSource()).scores.recoveryDays(TrendPeriod.month.days)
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

    /// Long texts read as summary, method and notes; notes or method can be missing (#343).
    @Test func longExplanationsAreSplitIntoParagraphs() {
        for kind in CardKind.allCases where kind.explanation.count > 240 {
            let paragraphs = kind.explanation.components(separatedBy: "\n\n")
            #expect((2...3).contains(paragraphs.count), "\(kind)")
            #expect(paragraphs.allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) }, "\(kind)")
        }
    }

    /// Two kinds can share a name, as Sleep's duration and stages do, and would read as the same row twice.
    @Test func relatedCardsAreNamedOnce() {
        for kind in CardKind.allCases {
            for related in [kind.basedOn, kind.affects] {
                #expect(Set(related.map(\.title)).count == related.count, "\(kind): \(related.map(\.title))")
            }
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
