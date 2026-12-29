import Foundation

/// The day-by-day scores behind the cards, trends and reports, and the weekly goal review's decision. Numbers only:
/// `SnapshotBuilder` puts them in words.
public nonisolated struct DailyScores: Sendable {
    let source: HealthDataSource
    let calendar: Calendar
    /// The moment scores are worked out for: now, or the end of a past day.
    let now: Date
    let goals: GoalHistory
    /// Days worked out once and shared by every caller passing the same memo (#258). One memo only holds scores for
    /// one source, calendar, `now` and goals.
    let memo: ReadCache

    /// `goals` has no default: without the user's, sleep is compared with the learned need even while an edited goal
    /// holds (#326).
    public init(source: HealthDataSource, calendar: Calendar = .current, now: Date, goals: GoalHistory,
                memo: ReadCache = ReadCache()) {
        self.source = source
        self.calendar = calendar
        self.now = now
        self.goals = goals
        self.memo = memo
    }

    /// History used for personal normal ranges, on the cards, trends and calendar alike.
    public static let baselineNights = 30
    private let baselineDays = DailyScores.baselineNights

    /// Start of each of the last `count` days, oldest first, ending today.
    public func lastDays(_ count: Int) -> [Date] {
        calendar.dayStarts(count, endingOn: now)
    }

    /// False at the end of a past day.
    public var isToday: Bool { calendar.isDateInToday(now) }

    // MARK: - Goal review

    /// Whether the weekly review keeps goals from rising: a body warning, poor readiness or a very high load ratio.
    public func shouldHoldGoalIncreases() async throws -> Bool {
        var input = TrainingPlan.Input()
        input.bodyWarning = try await bodyWarning()
        input.readiness = try await readinessDays(7).last?.result
        input.loadRatio = try await strainDays(1)?.last?.ratio?.value
        return input.shouldHoldGoalIncreases
    }

    // MARK: - Body warning

    /// Today's resting heart rate warning, else its HRV warning.
    public func bodyWarning() async throws -> Recommendation? {
        if let warning = restingHeartRateWarning(try await source.daily(.restingHeartRate, days: baselineDays + 1)) { return warning }
        return hrvWarning(nights: try await hrvStatusNights())
    }

    /// A warning when today's resting heart rate, the last of `series`, is above the normal range of the days before.
    /// Nil on past days, and until today has a reading.
    public func restingHeartRateWarning(_ series: [DayValue]) -> Recommendation? {
        guard isToday, let latest = series.last?.value,
              let normal = Baseline.normalRange(history: series.dropLast().compactMap(\.value),
                                                minimumHalfWidth: QuantityMetric.restingHeartRate.minimumHalfWidth)
        else { return nil }
        return Recommendations.restingHeartRate(latest, normal: normal)
    }

    /// A warning when HRV Status is low in the week ending last night, the last of `nights`. Nil on past days, and
    /// until last night's HRV has arrived: not from the night before, as for resting heart rate.
    public func hrvWarning(nights: [Double?]) -> Recommendation? {
        guard isToday, let last = nights.last, last != nil else { return nil }
        return HRVStatus.status(nights: nights, endingAt: nights.count - 1).flatMap { Recommendations.hrv($0.state) }
    }

    /// Overnight HRV, oldest first: the nights HRV Status needs on each of the last 7 days, for its chart.
    public func hrvStatusNights() async throws -> [Double?] {
        try await source.overnight(days: HRVStatus.baselineNights + HRVStatus.window + 7 - 1).map(\.hrv)
    }

    // MARK: - Sleep

    /// The sleep need for each night ending on the last `count` days, oldest first: the user's edited goal
    /// while it holds, otherwise today's personal need.
    public func sleepGoals(_ count: Int) async throws -> [DayValue] {
        let personal = try await personalSleepNeed()
        return lastDays(count).map { DayValue(day: $0, value: goals.value(.sleep, on: $0) ?? personal) }
    }

    /// Sleep need without a goal, from the free nights of the last `SleepNeed.learningDays` days.
    public func personalSleepNeed(fallback: TimeInterval = SleepNeed.baseline) async throws -> TimeInterval {
        let free = try await source.sleepNights(days: SleepNeed.learningDays)
            .filter { calendar.isDateInWeekend($0.wakeDay) && $0.asleep > 0 }
        return SleepNeed.personal(freeNights: free.map(\.asleep), age: try await source.age(), fallback: fallback)
    }

    /// The Sleep Regularity Index for the week ending at noon on each of the last `count` days, oldest first.
    /// Today's week ends now. `hasData` is false without any sleep record in that week.
    public func sleepRegularity(_ count: Int) async throws -> [(day: Date, hasData: Bool, index: Double?)] {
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

    /// The sleep score of the night ending on each of the last `count` days, oldest first. `hasData` is false
    /// without any sleep that night; `result` is also nil without stages, from either a timeline or totals.
    public func sleepScoreDays(_ count: Int) async throws -> [(day: Date, hasData: Bool, result: SleepScore.Result?)] {
        try await memo.value("sleepScoreDays|\(count)") { try await computeSleepScoreDays(count) }
    }

    private func computeSleepScoreDays(_ count: Int) async throws -> [(day: Date, hasData: Bool, result: SleepScore.Result?)] {
        let days = lastDays(count + SleepScore.bedtimeDays)
        let first = calendar.dayStart(byAdding: -1, to: days[0])
        let periods = try await source.sleepPeriods(in: DateInterval(start: first, end: max(now, first)))
        let byNight = Dictionary(grouping: periods) { SleepNight.wakeDay(forEnd: $0.end, calendar: calendar) }
            .mapValues { SleepNight.mainSleep($0, start: \.start, end: \.end) }
        // When each night's sleep started, from its wake day's midnight, so starts on both sides of midnight compare.
        let starts = days.map { day in
            byNight[day]?.filter { $0.stage != .awake }.map(\.start).min()?.timeIntervalSince(day)
        }
        // Stage totals stand in for nights without a stage timeline, such as Garmin's (#100).
        let totals = Dictionary(try await source.sleepNights(days: count).map { ($0.wakeDay, $0) }) { first, _ in first }
        let age = try await source.age()
        return days.indices.suffix(count).map { index in
            let day = days[index]
            let delay = starts[index].flatMap {
                SleepScore.bedtimeDelay(start: $0, previous: starts[(index - SleepScore.bedtimeDays)..<index].compactMap { $0 })
            }
            let quality = SleepScore.quality(byNight[day] ?? []) ?? totals[day].flatMap(SleepScore.quality)
            return (day, starts[index] != nil, SleepScore.score(quality: quality, bedtimeDelay: delay, age: age))
        }
    }

    // MARK: - Recovery and training

    /// Recovery for each of the last `count` days, oldest first, with each input's check. `hasData` is false
    /// without overnight HRV or heart rate; `result` is also nil while calibrating, and `checks` empty.
    public func recoveryDays(_ count: Int) async throws
        -> [(day: Date, hasData: Bool, result: Recovery.Result?, checks: [Recovery.Check])] {
        try await memo.value("recoveryDays|\(count)") { try await computeRecoveryDays(count) }
    }

    private func computeRecoveryDays(_ count: Int) async throws
        -> [(day: Date, hasData: Bool, result: Recovery.Result?, checks: [Recovery.Check])] {
        let overnight = try await source.overnight(days: baselineDays + count)
        let breathing = try await source.daily(.respiratoryRate, days: overnight.count)
        let nights = try await source.sleepNights(days: overnight.count)
        let asleep = Dictionary(nights.map { ($0.wakeDay, $0.asleep) }, uniquingKeysWith: { first, _ in first })

        return (overnight.count - count..<overnight.count).map { index in
            let history = (index - baselineDays)..<index
            let input = Recovery.Input(
                hrv: overnight[index].hrv,
                hrvHistory: overnight[history].compactMap(\.hrv),
                restingHeartRate: overnight[index].heartRate,
                restingHeartRateHistory: overnight[history].compactMap(\.heartRate),
                asleep: asleep[overnight[index].wakeDay],
                respiratoryRate: breathing[index].value,
                respiratoryRateHistory: breathing[history].compactMap(\.value)
            )
            let hasData = overnight[index].hrv != nil || overnight[index].heartRate != nil
            return (overnight[index].wakeDay, hasData, Recovery.status(input), Recovery.checks(input) ?? [])
        }
    }

    /// Each of the last `count` days' load (nil without heart rate), its acute:chronic ratio and its 7-day
    /// monotony and strain, oldest first. Nil altogether without a max heart rate to set the zones. Today's week and
    /// ratio end yesterday: a day under way would read as an easy day, hide a monotonous week and sag the ratio (#204).
    /// `share` is the day's load against the average of the 28 days before it, so the first day needs all of those.
    public func strainDays(_ count: Int) async throws -> [(day: Date, load: Double?, ratio: Strain.Ratio?, week: Strain.Week?,
                                                              share: Strain.DayShare?)]? {
        try await memo.value("strainDays|\(count)") { try await computeStrainDays(count) }
    }

    private func computeStrainDays(_ count: Int) async throws -> [(day: Date, load: Double?, ratio: Strain.Ratio?, week: Strain.Week?,
                                                       share: Strain.DayShare?)]? {
        guard let maxHeartRate = Resources.maxHeartRate(age: try await source.age(),
                                                        highestRecorded: try await source.highestHeartRate(days: 365))
        else { return nil }
        let days = lastDays(count + Strain.chronicDays)
        let heartRate = try await source.heartRate(in: DateInterval(start: days[0], end: max(now, days[0])))
        let byDay = Dictionary(grouping: heartRate) { calendar.startOfDay(for: $0.date) }
        let loads = days.map { day in
            byDay[day].map { Strain.load(heartRate: $0, end: min(now, calendar.dayStart(byAdding: 1, to: day)),
                                         maxHeartRate: maxHeartRate) }
        }
        return (days.count - count..<days.count).map {
            let end = calendar.isDateInToday(days[$0]) ? $0 - 1 : $0
            return (days[$0], loads[$0], Strain.ratio(loads: loads, endingAt: end), Strain.week(loads: loads, endingAt: end),
                    Strain.dayShare(loads: loads, at: $0))
        }
    }

    /// When recovery from the last 3 days' workouts ends (nil once recovered) and when the latest workout ended
    /// (nil without workouts). Nil altogether without a max heart rate to set the zones.
    public func recoveryTimeStatus() async throws -> (recoveredAt: Date?, lastWorkoutEnd: Date?)? {
        guard let maxHeartRate = Resources.maxHeartRate(age: try await source.age(),
                                                        highestRecorded: try await source.highestHeartRate(days: 365))
        else { return nil }
        let summaries = try await source.workouts(days: 4).filter { $0.start.addingTimeInterval($0.duration) <= now }
        guard let lastEnd = summaries.map({ $0.start.addingTimeInterval($0.duration) }).max() else { return (nil, nil) }
        let workouts = try await recoveryWorkouts(summaries, maxHeartRate: maxHeartRate)
        let today = calendar.startOfDay(for: now)
        let wake = try await source.overnight(days: 1).last.flatMap { $0.wakeDay == today ? $0.wakeTime : nil }
        let morning = try await recoveryDays(1).last?.result?.rating
        return (RecoveryTime.recoveredAt(workouts: workouts, maxHeartRate: maxHeartRate, now: now,
                                         wake: wake, morningRecovery: morning), lastEnd)
    }

    /// `summaries` for Recovery Time, with time in zones from each one's heart rate timeline when it has one.
    /// The timeline is read live, so a failed read (a locked phone, no network) falls back to the average.
    private func recoveryWorkouts(_ summaries: [WorkoutSummary], maxHeartRate: Double) async throws -> [RecoveryTime.Workout] {
        var workouts: [RecoveryTime.Workout] = []
        for summary in summaries {
            let end = summary.start.addingTimeInterval(summary.duration)
            let heartRate = (try? await source.workoutDetail(summary).heartRate) ?? []
            workouts.append(RecoveryTime.Workout(
                end: end, duration: summary.duration, averageHeartRate: summary.averageHeartRate,
                zoneSeconds: heartRate.isEmpty ? nil : IntensityZones.time(heartRate, end: end, maxHeartRate: maxHeartRate)))
        }
        return workouts
    }

    /// Training readiness on each of the last `count` days, oldest first: today as of now, earlier days as of
    /// their end. Nil while fewer than `TrainingReadiness.minimumInputs` inputs are measured.
    public func readinessDays(_ count: Int) async throws -> [(day: Date, result: TrainingReadiness.Result?)] {
        try await memo.value("readinessDays|\(count)") { try await computeReadinessDays(count) }
    }

    private func computeReadinessDays(_ count: Int) async throws -> [(day: Date, result: TrainingReadiness.Result?)] {
        let days = lastDays(count)
        let history = TrainingReadiness.historyDays
        let sleepScores = try await sleepScoreDays(count)
        let strain = try await strainDays(count)
        let recovery = try await recoveryDays(count)
        let overnight = try await source.overnight(days: HRVStatus.baselineNights + HRVStatus.window + count - 1)
        let hrv = overnight.map(\.hrv)
        let nights = try await source.sleepNights(days: count + history - 1)
        let asleep = Dictionary(nights.map { ($0.wakeDay, $0.asleep) }, uniquingKeysWith: { first, _ in first })
        let needs = try await sleepGoals(count + history - 1)
        let maxHeartRate = Resources.maxHeartRate(age: try await source.age(),
                                                  highestRecorded: try await source.highestHeartRate(days: 365))
        var workouts: [RecoveryTime.Workout] = []
        if let maxHeartRate {
            workouts = try await recoveryWorkouts(try await source.workouts(days: count + 3), maxHeartRate: maxHeartRate)
        }

        return days.indices.map { index in
            let at = min(now, calendar.dayStart(byAdding: 1, to: days[index]))
            let night = overnight.count - count + index
            var input = TrainingReadiness.Input()
            input.sleepScore = sleepScores[index].result?.rating
            if let maxHeartRate {
                let wake = overnight[night].wakeTime.flatMap { $0 <= at ? $0 : nil }
                input.recovering = RecoveryTime.recoveredAt(workouts: workouts, maxHeartRate: maxHeartRate, now: at,
                                                            wake: wake, morningRecovery: recovery[index].result?.rating) != nil
            }
            input.hrvStatus = HRVStatus.status(nights: hrv, endingAt: night)?.state
            input.loadRatio = strain?[index].ratio?.value
            // The 3 nights ending on this one; the history arrays start `history - 1` days earlier.
            let window = index...(index + history - 1)
            let slept = window.compactMap { asleep[needs[$0].day].flatMap { $0 > 0 ? $0 : nil } }
            input.recentSleep = slept.count == history ? Baseline.average(slept) : nil
            input.recentNeed = Baseline.average(window.compactMap { needs[$0].value }) ?? SleepNeed.baseline
            return (days[index], TrainingReadiness.status(input))
        }
    }
}
