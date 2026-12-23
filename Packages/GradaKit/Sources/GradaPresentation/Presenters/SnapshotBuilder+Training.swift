import Foundation
import GradaDomain

nonisolated extension SnapshotBuilder {
    // MARK: - Training

    /// Race times from the latest VO₂ max, and their trend against the reading about 4 weeks before it. A latest
    /// VO₂ max that gives no race time (0, a source's "no data") shows as no VO₂ max (#249).
    func racePredictor() async throws -> CardSnapshot {
        let readings = try await source.daily(.vo2Max, days: 90).filter { $0.value != nil }
        guard let latest = readings.last, let vo2Max = latest.value else { return .noData(period: String(localized: "Latest", bundle: .module)) }
        let times = RacePredictor.distances.compactMap { distance in
            RacePredictor.time(meters: distance.meters, vo2Max: vo2Max).map { (value: Self.raceTime($0), label: distance.name) }
        }
        guard times.count == RacePredictor.distances.count else { return .noData(period: String(localized: "Latest", bundle: .module)) }
        let monthBefore = calendar.dayStart(byAdding: -28, to: latest.day)
        let earlier = readings.last(where: { $0.day <= monthBefore }) ?? (readings.count > 1 ? readings.first : nil)
        return CardSnapshot(
            period: dayLabel(latest.day),
            value: earlier?.value.map { RacePredictor.trend(from: $0, to: vo2Max).word } ?? String(localized: "First estimate", bundle: .module),
            comparison: String(localized: "From VO₂ max \(format(vo2Max, 1))", bundle: .module),
            detail: .stats(times)
        )
    }

    /// Today's load so far, with the 7-day against 28-day ratio and the last 7 days' loads. The ratio ends yesterday
    /// (#204), so its rating colours only its own line, never today's number (#279).
    func strain() async throws -> CardSnapshot {
        guard let days = try await strainDays(7) else {
            return CardSnapshot(period: todayLabel, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs your age or max heart rate", bundle: .module))
        }
        guard let today = days.last, let load = today.load else { return .noData(period: todayLabel) }
        let period = isToday ? String(localized: "\(todayLabel) · so far", bundle: .module) : todayLabel
        var snapshot = CardSnapshot(period: period, value: format(load, 0), unit: "TRIMP",
                                    chart: .bars(days.map { $0.load ?? 0 }))
        snapshot.dayShare = today.share
        if let ratio = today.ratio {
            let word = Strain.level(ratio.value).word, value = format(ratio.value, 2)
            snapshot.comparison = isToday
                ? String(localized: "7 vs 28 days to yesterday: \(word) · \(value)", bundle: .module,
                         comment: "Load card: the acute:chronic load ratio of the 7 and 28 days ending yesterday, e.g. High · 1.42")
                : String(localized: "7 vs 28 days: \(word) · \(value)", bundle: .module,
                         comment: "Load card on a past day: the acute:chronic load ratio of the 7 and 28 days ending that day")
            snapshot.comparisonRating = Strain.rating(ratio.value)
            snapshot.recommendation = isToday ? Recommendations.load(ratio: ratio.value) : nil
        } else {
            snapshot.comparison = String(localized: "Ratio needs \(Strain.minimumChronicDays) days", bundle: .module)
        }
        if isToday, snapshot.recommendation == nil, let week = today.week {
            snapshot.recommendation = Recommendations.monotony(week.monotony)
        }
        return snapshot
    }

    /// Each of the last `count` days' load (nil without heart rate), its acute:chronic ratio and its 7-day
    /// monotony and strain, oldest first. Nil altogether without a max heart rate to set the zones. Today's week and
    /// ratio end yesterday: a day under way would read as an easy day, hide a monotonous week and sag the ratio (#204).
    /// `share` is the day's load against the average of the 28 days before it, so the first day needs all of those.
    func strainDays(_ count: Int) async throws -> [(day: Date, load: Double?, ratio: Strain.Ratio?, week: Strain.Week?,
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

    /// Hours left until recovered from the last few days' workouts, counting down with the clock.
    func recoveryTime() async throws -> CardSnapshot {
        guard let status = try await recoveryTimeStatus() else {
            return CardSnapshot(period: nowLabel, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs your age or max heart rate", bundle: .module))
        }
        guard let recovered = status.recoveredAt, let lastEnd = status.lastWorkoutEnd else {
            if status.lastWorkoutEnd == nil, try await source.workouts(days: 30).isEmpty { return .noData(period: nowLabel) }
            return CardSnapshot(period: nowLabel, value: String(localized: "Recovered", bundle: .module),
                                comparison: String(localized: "Ready for hard training", bundle: .module),
                                tone: .good, rating: .good, chart: .progress(value: 1, goal: 1))
        }
        let left = recovered.timeIntervalSince(now)
        let total = recovered.timeIntervalSince(lastEnd)
        let time = recovered.formatted(date: .omitted, time: .shortened)
        let until = calendar.isDate(recovered, inSameDayAs: now)
            ? String(localized: "Until \(time)", bundle: .module)
            : String(localized: "Until \(recovered.formatted(.dateTime.weekday(.abbreviated))) \(time)", bundle: .module)
        return CardSnapshot(
            period: nowLabel,
            value: "\(Int((left / 3600).rounded(.up)))",
            unit: String(localized: "h", bundle: .module, comment: "Unit: hours"),
            comparison: until,
            rating: .fair,
            chart: .progress(value: total - left, goal: total)
        )
    }

    /// When recovery from the last 3 days' workouts ends (nil once recovered) and when the latest workout ended
    /// (nil without workouts). Nil altogether without a max heart rate to set the zones.
    func recoveryTimeStatus() async throws -> (recoveredAt: Date?, lastWorkoutEnd: Date?)? {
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
    func recoveryWorkouts(_ summaries: [WorkoutSummary], maxHeartRate: Double) async throws -> [RecoveryTime.Workout] {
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

    func lastWorkout() async throws -> CardSnapshot {
        guard let workout = try await source.workouts(days: 30).first else { return .noData(period: String(localized: "Last 30 days", bundle: .module)) }
        return workoutSnapshot(workout)
    }

    /// A Last Workout card for one workout.
    func workoutSnapshot(_ workout: WorkoutSummary) -> CardSnapshot {
        CardSnapshot(
            period: String(localized: "\(dayLabel(workout.start)), \(workout.start.formatted(date: .omitted, time: .shortened))", bundle: .module),
            value: DurationText.hoursMinutes(workout.duration),
            comparison: workout.name,
            detail: .workout(workout)
        )
    }

    func weeklyTraining() async throws -> CardSnapshot {
        let recent = try await source.workouts(days: 7)
        let workouts = recent.count
        guard workouts > 0 else { return .noData(period: String(localized: "Last 7 days", bundle: .module)) }
        let minutes = workoutMinutesPerDay(recent, days: 7)
        let day = calendar.startOfDay(for: now)
        let goal = goals.value(.workouts, on: day)
        let isLearning = goals.isLearning(.workouts, on: day)
        let count = workouts == 1 ? String(localized: "1 workout", bundle: .module) : String(localized: "\(workouts) workouts", bundle: .module)
        return CardSnapshot(
            period: String(localized: "Last 7 days", bundle: .module),
            value: DurationText.hoursMinutes(minutes.reduce(0, +) * 60),
            comparison: goal.map { goal in
                if isLearning { return Self.learningProgress(count, of: format(goal, 0)) }
                return workouts == 1 ? String(localized: "1 workout of \(format(goal, 0))", bundle: .module)
                    : String(localized: "\(workouts) workouts of \(format(goal, 0))", bundle: .module)
            } ?? count,
            isGoalLearning: isLearning,
            rating: goal.flatMap { DayRatings.goalProgress(Double(workouts), goal: $0, isLearning: isLearning) },
            chart: .bars(minutes)
        )
    }

    /// Workout time over the last 28 days against the 28 before them: whole weeks, so both hold the same weekdays.
    func fourWeekTraining() async throws -> CardSnapshot {
        let days = 28
        let period = String(localized: "Last \(days) days", bundle: .module)
        let workouts = try await source.workouts(days: days * 2)
        guard !workouts.isEmpty else { return .noData(period: period) }
        let minutes = workoutMinutesPerDay(workouts, days: days * 2)
        let current = Self.runningTotal(minutes.suffix(days)), previous = Self.runningTotal(minutes.prefix(days))
        let total = current.last ?? 0, before = previous.last ?? 0
        return CardSnapshot(
            period: period,
            value: DurationText.hoursMinutes(total * 60),
            comparison: before > 0 ? Self.fourWeekComparison(total, before: before) : nil,
            chart: .cumulative(current, previous: before > 0 ? previous : nil)
        )
    }

    /// Compares whole minutes, as shown, so a difference never reads as "0m less".
    private static func fourWeekComparison(_ minutes: Double, before: Double) -> String {
        let change = minutes.rounded() - before.rounded()
        let amount = DurationText.hoursMinutes(abs(change) * 60)
        if change == 0 { return String(localized: "Same as the 28 days before", bundle: .module, comment: "Training Volume card: no change in workout time") }
        return change < 0
            ? String(localized: "\(amount) less than the 28 days before", bundle: .module,
                     comment: "Training Volume card: the change in workout time, e.g. 1h 42m less than the 28 days before")
            : String(localized: "\(amount) more than the 28 days before", bundle: .module,
                     comment: "Training Volume card: the change in workout time, e.g. 1h 42m more than the 28 days before")
    }

    private static func runningTotal(_ values: some Sequence<Double>) -> [Double] {
        var total = 0.0
        return values.map { total += $0; return total }
    }

    func sports(days: Int) async throws -> CardSnapshot {
        let period = String(localized: "Last \(days) days", bundle: .module)
        let workouts = try await source.workouts(days: days)
        guard !workouts.isEmpty else { return .noData(period: period) }
        // The total sits in the period line, so the split gets the card's height; the value isn't drawn.
        let total = DurationText.hoursMinutes(workouts.reduce(0) { $0 + $1.duration })
        return CardSnapshot(period: String(localized: "\(period) · \(total)", bundle: .module), value: total,
                            detail: .sports(WorkoutDay.sportTotals(workouts, limit: 4)))
    }

    func last30Days() async throws -> CardSnapshot {
        let workouts = try await source.workouts(days: 30)
        // The count sits in the period line, so the calendar gets the card's height; the value isn't drawn.
        return CardSnapshot(
            period: workouts.isEmpty ? String(localized: "No workouts", bundle: .module)
                : workouts.count == 1 ? String(localized: "1 workout", bundle: .module) : String(localized: "\(workouts.count) workouts", bundle: .module),
            value: "\(workouts.count)",
            unit: workouts.count == 1 ? String(localized: "workout", bundle: .module) : String(localized: "workouts", bundle: .module),
            detail: .days(workoutDays(workouts, days: 30))
        )
    }

    /// Each of the last `days` days' workouts by sport, oldest first.
    private func workoutDays(_ workouts: [WorkoutSummary], days: Int) -> [WorkoutDay] {
        let byDay = WorkoutDay.byDay(workouts, calendar: calendar)
        return lastDays(days).map { byDay[$0] ?? WorkoutDay() }
    }

    private func workoutMinutesPerDay(_ workouts: [WorkoutSummary], days: Int) -> [Double] {
        let dayStarts = lastDays(days)
        var minutes = Array(repeating: 0.0, count: days)
        for workout in workouts {
            if let index = dayStarts.firstIndex(of: calendar.startOfDay(for: workout.start)) {
                minutes[index] += workout.duration / 60
            }
        }
        return minutes
    }
}

nonisolated extension SnapshotBuilder {
    /// Today's session from what the cards show. `warning` is a resting heart rate or HRV warning.
    func trainingSuggestion(warning: Recommendation?) async throws -> TrainingPlan.Suggestion {
        let week = try await weekTraining()
        var input = TrainingPlan.Input()
        input.readiness = try await readinessDays(7).last?.result
        input.bodyWarning = warning
        input.loadRatio = try await strainDays(1)?.last?.ratio?.value
        input.recoveredAt = try await recoveryTimeStatus()?.recoveredAt
        (input.workouts, input.workoutsGoal) = (week.workouts, week.workoutsGoal)
        (input.intensityMinutes, input.intensityGoal) = (week.intensityMinutes, week.intensityGoal)
        return TrainingPlan.suggest(input)
    }

    private func bodyWarning() async throws -> Recommendation? {
        var warning = try await vital(.restingHeartRate, .current).recommendation
        if warning == nil { warning = try await hrvStatus(.current).recommendation }
        return warning
    }

    public func shouldHoldGoalIncreases() async throws -> Bool {
        var input = TrainingPlan.Input()
        input.bodyWarning = try await bodyWarning()
        input.readiness = try await readinessDays(7).last?.result
        input.loadRatio = try await strainDays(1)?.last?.ratio?.value
        return input.shouldHoldGoalIncreases
    }

    /// Training Readiness's advice: the session the morning report would suggest now, with the same warnings it takes.
    func trainingRecommendation() async throws -> Recommendation {
        let suggestion = try await trainingSuggestion(warning: bodyWarning())
        return TrainingPlan.recommendation(suggestion.level, reason: suggestion.reason)
    }

    /// Workouts and intensity minutes over the last 7 days, with the established goals used for coaching.
    func weekTraining() async throws -> (workouts: Int, workoutsGoal: Double?, intensityMinutes: Double?, intensityGoal: Double?) {
        let day = calendar.startOfDay(for: now)
        let intensity = try await intensityDays(7).compactMap(\.value)
        return (try await source.workouts(days: 7).count, goals.isLearning(.workouts, on: day) ? nil : goals.value(.workouts, on: day),
                intensity.isEmpty ? nil : intensity.reduce(0, +),
                goals.isLearning(.intensityMinutes, on: day) ? nil : goals.value(.intensityMinutes, on: day))
    }
}
