import Foundation
import GradaDomain

nonisolated extension SnapshotBuilder {
    // MARK: - Sleep

    /// The night that ended today; until there is one (e.g. just after midnight), yesterday's.
    /// Sleep stages always shows the 7 nights; Sleep shows them only as its 7-day variant, filling toward the goal.
    func sleep(withStages: Bool, _ variant: CardVariant) async throws -> CardSnapshot {
        let nights = try await source.sleepNights(days: 8)
        let byDay = Dictionary(nights.map { ($0.wakeDay, $0) }, uniquingKeysWith: { first, _ in first })
        let days = lastDays(7)
        let today = days[days.count - 1], yesterday = days[days.count - 2]
        let shown: (night: SleepNight, period: String)
        if let night = byDay[today], night.asleep > 0 {
            shown = (night, lastNightLabel)
        } else if let night = byDay[yesterday], night.asleep > 0 {
            shown = (night, yesterdayLabel)
        } else {
            return .noData(period: lastNightLabel)
        }

        let goalIndex = shown.night.wakeDay == today ? 1 : 0
        let goal = try await sleepGoals(2)[goalIndex].value ?? SleepNeed.baseline
        let isLearning = goals.isLearning(.sleep, on: shown.night.wakeDay)
        let comparison = isLearning
            ? Self.learningProgress(DurationText.hoursMinutes(shown.night.asleep), of: DurationText.hoursMinutes(goal))
            : String(localized: "\(Self.signedMinutes(shown.night.asleep - goal)) of \(DurationText.hoursMinutes(goal)) goal", bundle: .module)
        return CardSnapshot(
            period: shown.period,
            value: DurationText.hoursMinutes(shown.night.asleep),
            comparison: comparison,
            isGoalLearning: isLearning,
            chart: withStages ? .sleep(days.map { byDay[$0] })
                : variant == .week ? .sleep(days.map { byDay[$0] }, target: isLearning ? nil : goal / 3600)
                : .progress(value: shown.night.asleep, goal: goal),
            detail: withStages ? .sleepStages(shown.night.stages) : .none
        )
    }

    /// The sleep need for each night ending on the last `count` days, oldest first: the user's edited goal
    /// while it holds, otherwise today's personal need.
    func sleepGoals(_ count: Int) async throws -> [DayValue] {
        let personal = try await personalSleepNeed()
        return lastDays(count).map { DayValue(day: $0, value: goals.value(.sleep, on: $0) ?? personal) }
    }

    /// Sleep need without a goal, from the free nights of the last `SleepNeed.learningDays` days.
    public func personalSleepNeed(fallback: TimeInterval = SleepNeed.baseline) async throws -> TimeInterval {
        let free = try await source.sleepNights(days: SleepNeed.learningDays)
            .filter { calendar.isDateInWeekend($0.wakeDay) && $0.asleep > 0 }
        return SleepNeed.personal(freeNights: free.map(\.asleep), age: try await source.age(), fallback: fallback)
    }

    /// Each established night's shortfall below its need and the resulting sleep debt, oldest first.
    /// Provisional nights contribute no shortfall to coaching. Nil without sleep records.
    func sleepDebt(_ count: Int) async throws -> [(shortfall: TimeInterval, debt: TimeInterval)]? {
        let days = lastDays(count + SleepNeed.debtNights - 1)
        let nights = try await source.sleepNights(days: days.count)
        guard !nights.isEmpty else { return nil }
        let asleep = Dictionary(nights.map { ($0.wakeDay, $0.asleep) }, uniquingKeysWith: { first, _ in first })
        let measured = days.map { day in
            goals.isLearning(.sleep, on: day) ? nil : asleep[day].flatMap { $0 > 0 ? $0 : nil }
        }
        let shortfalls = SleepNeed.shortfalls(asleep: measured,
                                              need: try await sleepGoals(days.count).map { $0.value ?? SleepNeed.baseline })
        return Array(zip(shortfalls, SleepNeed.debt(shortfalls: shortfalls)).suffix(count))
            .map { (shortfall: $0.0, debt: $0.1) }
    }

    /// Tonight's need, the debt from the last 14 nights, and each of the last 7 nights' shortfall.
    func sleepNeed() async throws -> CardSnapshot {
        guard let nights = try await sleepDebt(7) else { return .noData(period: tonightLabel) }
        let need = try await tonightsNeed()
        let owed = nights[nights.count - 1].debt
        let bedtime = isToday ? try await bedtimePlan(need: need, debt: owed) : nil
        let isLearning = goals.isLearning(.sleep, on: calendar.startOfDay(for: now))
        let comparison = if isLearning {
            String(localized: "Learning", bundle: .module)
        } else if owed >= SleepNeed.minimumDebt {
            String(localized: "Sleep debt \(DurationText.hoursMinutes(owed)) · \(SleepNeed.debtNights) nights", bundle: .module)
        } else {
            String(localized: "No sleep debt", bundle: .module)
        }
        return CardSnapshot(
            period: tonightLabel,
            value: DurationText.hoursMinutes(need),
            comparison: comparison,
            isGoalLearning: isLearning,
            chart: isLearning ? .none : .bars(nights.map { $0.shortfall / 3600 }),
            recommendation: bedtime.map { Recommendations.bedtime($0, calendar: calendar) }
        )
    }

    /// Tonight's sleep need: the user's own goal, else the personal need.
    func tonightsNeed() async throws -> TimeInterval {
        if let goal = goals.value(.sleep, on: calendar.startOfDay(for: now)) { return goal }
        return try await personalSleepNeed()
    }

    /// The bedtime for a wake-up on `wakeDay` (tomorrow by default), from the last `Bedtime.nights` nights, paying
    /// back part of `debt`.
    public func bedtimePlan(need: TimeInterval, debt: TimeInterval = 0, wakeDay: Date? = nil) async throws -> Bedtime.Plan? {
        let asleep = Dictionary(try await source.sleepNights(days: Bedtime.nights).map { ($0.wakeDay, $0.asleep) },
                                uniquingKeysWith: { first, _ in first })
        let nights = try await source.overnight(days: Bedtime.nights).compactMap { night -> Bedtime.Night? in
            guard let start = night.bedtime, let end = night.wakeTime, let slept = asleep[night.wakeDay], slept > 0 else { return nil }
            return Bedtime.Night(wakeDay: night.wakeDay, start: start, end: end)
        }
        let tomorrow = calendar.dayStart(byAdding: 1, to: now)
        let payback = debt > 0 ? SleepNeed.payback(debt: debt, need: need, age: try await source.age()) : 0
        return Bedtime.plan(nights: nights, need: need, payback: payback, debt: debt, wakeDay: wakeDay ?? tomorrow,
                            calendar: calendar)
    }

    /// The Sleep Regularity Index over the last week, rated against UK Biobank adults, with the last 7 days.
    func sleepConsistency() async throws -> CardSnapshot {
        let period = String(localized: "Last \(SleepConsistency.days) days", bundle: .module)
        let days = try await sleepRegularity(7)
        guard days.contains(where: { $0.hasData }) else { return .noData(period: period) }
        guard let shown = days.last?.index ?? days.dropLast().last?.index else {
            return CardSnapshot(period: period, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs \(SleepConsistency.minimumDays) of \(SleepConsistency.days) nights", bundle: .module))
        }
        let rating = SleepConsistency.rating(shown)
        return CardSnapshot(
            period: period,
            value: format(shown, 0),
            comparison: String(localized: "Typical adult \(format(SleepConsistency.populationMedian, 0))", bundle: .module),
            tone: Self.tone(rating),
            rating: rating,
            chart: .bars(days.map { $0.index.map { max($0, 0) } }, target: 100,
                         ratings: days.map { $0.index.map(SleepConsistency.rating) }),
            recommendation: isToday ? Recommendations.sleepConsistency(shown) : nil
        )
    }

    /// The Sleep Regularity Index for the week ending at noon on each of the last `count` days, oldest first.
    /// Today's week ends now. `hasData` is false without any sleep record in that week.
    func sleepRegularity(_ count: Int) async throws -> [(day: Date, hasData: Bool, index: Double?)] {
        let days = lastDays(count)
        let noon = { (day: Date) in self.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)! }
        let first = calendar.date(byAdding: .day, value: -SleepConsistency.days, to: noon(days[0]))!
        let sleep = try await source.sleepPeriods(in: DateInterval(start: first, end: max(now, first)))
        return days.map { day in
            let start = calendar.date(byAdding: .day, value: -SleepConsistency.days, to: noon(day))!
            let hasData = sleep.contains { $0.stage != .awake && $0.end > start && $0.start < noon(day) }
            return (day, hasData, SleepConsistency.index(sleep: sleep, start: start, until: min(now, noon(day))))
        }
    }

    /// Last night's score; until last night is recorded, the night before's. Bars show the last 7 nights.
    func sleepScore() async throws -> CardSnapshot {
        let days = try await sleepScoreDays(7)
        let last = days.count - 1
        let shownIndex = days[last].hasData ? last : last - 1
        guard days[shownIndex].hasData else { return .noData(period: lastNightLabel) }
        let period = shownIndex == last ? lastNightLabel : yesterdayLabel
        guard let shown = days[shownIndex].result else {
            return CardSnapshot(period: period, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs sleep stages and \(SleepConsistency.minimumDays) of \(SleepConsistency.days) nights", bundle: .module))
        }
        return CardSnapshot(
            period: period,
            value: "\(shown.score)",
            comparison: shown.reason,
            tone: Self.tone(shown.rating),
            rating: shown.rating,
            chart: .bars(days.map { $0.result.map { Double($0.score) } }, target: 100, ratings: days.map { $0.result?.rating })
        )
    }

    /// The sleep score of the night ending on each of the last `count` days, oldest first. `hasData` is false
    /// without any sleep that night; `result` is also nil while the regularity index calibrates or without stages,
    /// from either a timeline or totals.
    func sleepScoreDays(_ count: Int) async throws -> [(day: Date, hasData: Bool, result: SleepScore.Result?)] {
        try await memo.value("sleepScoreDays|\(count)") { try await computeSleepScoreDays(count) }
    }

    private func computeSleepScoreDays(_ count: Int) async throws -> [(day: Date, hasData: Bool, result: SleepScore.Result?)] {
        let days = lastDays(count)
        let first = calendar.dayStart(byAdding: -1, to: days[0])
        let periods = try await source.sleepPeriods(in: DateInterval(start: first, end: max(now, first)))
        let byNight = Dictionary(grouping: periods) { SleepNight.wakeDay(forEnd: $0.end, calendar: calendar) }
            .mapValues { SleepNight.mainSleep($0, start: \.start, end: \.end) }
        // Stage totals stand in for nights without a stage timeline, such as Garmin's (#100).
        let totals = Dictionary(try await source.sleepNights(days: count).map { ($0.wakeDay, $0) }) { first, _ in first }
        let regularity = try await sleepRegularity(count)
        let needs = try await sleepGoals(count)
        let age = try await source.age()
        return days.indices.map { index in
            let night = byNight[days[index]] ?? []
            let hasData = night.contains { $0.stage != .awake }
            let quality = SleepScore.quality(night) ?? totals[days[index]].flatMap(SleepScore.quality)
            let result = SleepScore.score(quality: quality, need: needs[index].value ?? SleepNeed.baseline,
                                          regularity: regularity[index].index, age: age)
            return (days[index], hasData, result)
        }
    }
}
