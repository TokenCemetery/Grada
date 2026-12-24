import Foundation
import GradaDomain

/// A day's morning or evening report. Morning plans the day: how yesterday's advice went, today's focus and
/// training. Evening wraps it up and looks ahead: how the focus went, what drained and restored Resources,
/// what the week still needs and tonight's bedtime. Both keep a few cards and their recommendations.
public struct DailyReport {
    public enum Kind {
        /// Last night's sleep, recovery, vitals and readiness.
        case morning
        /// Today's activity and training against goals, and tonight's bedtime.
        case evening

        public var title: String {
            switch self {
            case .morning: String(localized: "Morning Report", bundle: .module)
            case .evening: String(localized: "Evening Report", bundle: .module)
            }
        }

        /// The cards it shows, in order.
        public var kinds: [CardKind] {
            switch self {
            case .morning: [.sleepScore, .sleepDuration, .recovery, .healthStatus, .trainingReadiness]
            case .evening: [.steps, .activeEnergy, .intensityMinutes, .weeklyTraining, .strain]
            }
        }

        /// Cards it doesn't show but takes recommendations from, besides its own.
        var adviceKinds: [CardKind] {
            switch self {
            case .morning: [.restingHeartRate, .hrvStatus, .strain]
            // Not Sleep Need: tonight's bedtime is the evening's focus, so the card's would list it twice.
            case .evening: []
            }
        }
    }

    let kind: Kind
    /// False when there's nothing to report: the morning report waits for the night that ended on its day.
    public var hasData = false
    var day: Date = .distantPast
    /// Picks each sentence's wording for `day`.
    var calendar: Calendar = .current
    public var snapshots: [CardKind: CardSnapshot] = [:]
    var recommendations: [Recommendation] = []
    /// Today only: the one thing that matters most. Morning: the training on a body warning or with a weekly
    /// goal behind, else the steps goal. Evening: tonight's bedtime.
    var focus: Recommendation?
    /// Morning, today only: the day's training when it isn't the focus.
    var training: Recommendation?
    /// How the advice before it went, focus first: yesterday's in the morning, this morning's in the evening.
    var followUps: [String] = []
    /// How the focus being followed up on went, for the notification's title.
    var focusOutcome: FollowUp.Outcome?
    /// Morning: resting heart rate or HRV is off.
    var bodyWarning = false
    /// Evening, today only.
    var resourcesRecap: String?
    var tomorrow: String?
    var bedtime: Date?
    /// Evening, today only: the evening report's time has come, so Journal's advice turns to tonight.
    var isEvening = false

    /// The report for the builder's day. Like the cards' recommendations, the plan and follow-ups come only for
    /// today, and loading today's saves its plan for tomorrow's follow-up. The evening's follow-up waits for the
    /// evening report's time, so a morning look at Journal doesn't judge a day that's only begun; a notification
    /// built ahead of that time, for it, passes `forNotification`.
    /// Cards whose advice the reports give in their own words: the morning's session and the evening's
    /// look at what the week still needs.
    static let ownAdvice: Set<CardKind> = [.trainingReadiness, .intensityMinutes]

    public static func load(_ kind: Kind, _ builder: SnapshotBuilder, dayPlans: any DayPlansStore,
                     defaults: UserDefaults = .standard, forNotification: Bool = false) async throws -> DailyReport {
        let day = builder.calendar.startOfDay(for: builder.now)
        if kind == .morning {
            let nights = try await builder.source.sleepNights(days: 1)
            guard nights.contains(where: { $0.wakeDay == day && $0.asleep > 0 }) else { return DailyReport(kind: kind) }
        }
        var report = DailyReport(kind: kind, hasData: true, day: day, calendar: builder.calendar)
        var warning: Recommendation?
        let cards = kind.adviceKinds + kind.kinds
        // Built in parallel, then read in order, so the warning and recommendations don't depend on which finishes first.
        let built = try await withThrowingTaskGroup(of: (CardKind, CardSnapshot).self) { group in
            for card in Set(cards) { group.addTask { (card, try await builder.snapshot(for: card)) } }
            var built: [CardKind: CardSnapshot] = [:]
            for try await (card, snapshot) in group { built[card] = snapshot }
            return built
        }
        for card in cards {
            let snapshot = built[card]!
            if kind.kinds.contains(card) { report.snapshots[card] = snapshot }
            if card == .restingHeartRate || card == .hrvStatus, warning == nil { warning = snapshot.recommendation }
            // Both reports take Strain's, so a card's advice is listed once.
            if let recommendation = snapshot.recommendation, !Self.ownAdvice.contains(card),
               !report.recommendations.contains(where: { $0.readsSame(as: recommendation) }) {
                report.recommendations.append(recommendation)
            }
        }
        guard builder.isToday else { return report }
        switch kind {
        case .morning: try await report.planDay(builder, warning: warning, dayPlans: dayPlans)
        case .evening: try await report.wrapUpDay(builder, dayPlans: dayPlans, defaults: defaults, forNotification: forNotification)
        }
        try await report.measureStepsAgainstPlan(builder, dayPlans: dayPlans)
        return report
    }

    private mutating func planDay(_ builder: SnapshotBuilder, warning: Recommendation?, dayPlans: any DayPlansStore) async throws {
        let suggestion = try await builder.trainingSuggestion(warning: warning)
        let stepsGoal = builder.goals.isLearning(.steps, on: day) ? nil : builder.goals.value(.steps, on: day)
        let plan = dayPlans.saveMorning(
            DayPlan(focus: suggestion.isPriority || stepsGoal == nil ? .training : .steps, training: suggestion.level,
                    trainingBasis: suggestion.basis, trainingGoal: suggestion.weeklyGoal?.rawValue,
                    stepsGoal: stepsGoal, bodyWarning: warning != nil),
            for: day, goals: builder.goals, calendar: calendar)
        // From the saved plan, so the report keeps saying what it said this morning.
        let training = TrainingPlan.recommendation(plan.training ?? suggestion.level, reason: plan.trainingReasonText ?? suggestion.reason)
        if plan.focus == .steps, let goal = plan.stepsGoal {
            focus = Recommendations.stepsGoal(goal)
            self.training = training
        } else {
            focus = training
        }
        bodyWarning = plan.bodyWarning == true

        let yesterday = calendar.dayStart(byAdding: -1, to: day)
        guard let past = dayPlans.plan(for: yesterday, calendar: calendar) else { return }
        let lastNight = try await builder.source.overnight(days: 1).last.flatMap { $0.wakeDay == day ? $0.bedtime : nil }
        let checks = try await DayChecks(builder, day: yesterday)
        for item in Self.followUpOrder(past.focus) {
            var result: (text: String, outcome: FollowUp.Outcome)?
            if item == .bedtime, let planned = past.bedtime, let lastNight,
               let outcome = FollowUp.bedtime(planned: planned, actual: lastNight) {
                if outcome == .missed, builder.goals.isLearning(.sleep, on: yesterday) { continue }
                result = (ReportText.bedtime(actual: lastNight, outcome, sleptWell: snapshots[.sleepScore]?.rating == .good,
                                             day: day, calendar: calendar), outcome)
            } else {
                result = checks.followUp(item, plan: past, .yesterday, day: day)
            }
            guard let result else { continue }
            if item == past.focus { focusOutcome = result.outcome }
            followUps.append(result.text)
        }
    }

    private mutating func wrapUpDay(_ builder: SnapshotBuilder, dayPlans: any DayPlansStore, defaults: UserDefaults,
                                    forNotification: Bool) async throws {
        let tonight = try await builder.bedtimePlan(need: try await builder.tonightsNeed(),
                                                    debt: try await builder.sleepDebt(1)?.last?.debt ?? 0)
        let usualBedtime = SleepSchedule.bedtime(on: day, usual: tonight?.usualBedtime, defaults: defaults, calendar: calendar)
        isEvening = builder.now >= usualBedtime.addingTimeInterval(-SleepSchedule.windDown(defaults))
        if forNotification || isEvening, let plan = dayPlans.plan(for: day, calendar: calendar),
           let planned = plan.focus,
           let result = try await DayChecks(builder, day: day).followUp(planned, plan: plan, .today, day: day) {
            focusOutcome = result.outcome
            followUps.append(result.text)
        }
        resourcesRecap = try await builder.resourcesContributions().flatMap { ReportText.resources($0.amounts) }
        let week = try await builder.weekTraining()
        tomorrow = ReportText.tomorrow(workouts: week.workouts, workoutsGoal: week.workoutsGoal,
                                       intensityMinutes: week.intensityMinutes, intensityGoal: week.intensityGoal)
        if let tonight {
            bedtime = tonight.bedtime
            focus = Recommendations.bedtime(tonight, calendar: calendar)
            dayPlans.saveBedtime(tonight.bedtime, for: day, calendar: calendar)
        }
    }

    /// With a steps focus, the Steps card's walking advice counts toward the target saved with the focus, as its
    /// follow-up and the afternoon check-in do, so a goal changed since doesn't ask for more steps than the plan (#282).
    private mutating func measureStepsAgainstPlan(_ builder: SnapshotBuilder, dayPlans: any DayPlansStore) async throws {
        guard let plan = dayPlans.plan(for: day, calendar: calendar), plan.focus == .steps,
              let goal = plan.stepsGoal,
              let index = recommendations.firstIndex(where: { $0.dailyOrder == Recommendations.stepsOrder }),
              let steps = try await builder.source.daily(.steps, days: 1).last?.value else { return }
        recommendations[index] = Recommendations.steps(today: steps, goal: goal)
    }

    /// The focus first, then last night's bedtime.
    static func followUpOrder(_ focus: DayPlan.Focus?) -> [DayPlan.Focus] {
        guard let focus, focus != .bedtime else { return [.bedtime] }
        return [focus, .bedtime]
    }

    /// How last night went, by the body warning and Sleep Score's rating.
    var morningStatus: ReportText.MorningStatus {
        if bodyWarning { return .bodyWarning }
        return switch snapshots[.sleepScore]?.rating {
        case .good?: .sleptWell
        case .poor?: .poorNight
        default: .ordinary
        }
    }

    /// A greeting, then one sentence: how things stand and the one thing for now, today's focus or tonight's
    /// bedtime. Journal keeps the detailed follow-ups.
    public func notificationBody(name: String?) -> String {
        let sentence = switch kind {
        case .morning: focus.map { ReportText.morningNotification(morningStatus, focus: $0, day: day, calendar: calendar) }
        case .evening: bedtime.map { ReportText.eveningNotification(focusOutcome, bedtime: $0, day: day, calendar: calendar) }
        }
        return ReportText.notification(kind == .morning ? .morning : .evening, name: name,
                                       sentence ?? String(localized: "Your report is ready in Journal.", bundle: .module))
    }
}

/// A day's steps and workouts, to follow up on its plan.
private struct DayChecks {
    let steps: Double?
    let workouts: [WorkoutSummary]
    let maxHeartRate: Double?
    let calendar: Calendar
    let checkedDay: Date
    let goals: GoalHistory

    /// `day` is today or yesterday.
    init(_ builder: SnapshotBuilder, day: Date) async throws {
        let calendar = builder.calendar
        let isToday = calendar.isDate(day, inSameDayAs: builder.now)
        let series = try await builder.source.daily(.steps, days: 2)
        steps = isToday ? series.last?.value : series.dropLast().last?.value
        workouts = try await builder.source.workouts(days: 2).filter { calendar.isDate($0.start, inSameDayAs: day) }
        maxHeartRate = Resources.maxHeartRate(age: try await builder.source.age(),
                                              highestRecorded: try await builder.source.highestHeartRate(days: 365))
        self.calendar = calendar
        checkedDay = day
        goals = builder.goals
    }

    /// Training and steps; the bedtime needs the night after, so the morning report checks it itself.
    func followUp(_ item: DayPlan.Focus, plan: DayPlan, _ when: ReportText.When, day: Date) -> (text: String, outcome: FollowUp.Outcome)? {
        switch item {
        case .training:
            guard let level = plan.training,
                  let outcome = FollowUp.training(level, workouts: workouts, maxHeartRate: maxHeartRate) else { return nil }
            if outcome == .missed, level == .moderate || level == .hard, !plan.canNudgeTraining(in: goals, on: checkedDay) {
                return nil
            }
            return (ReportText.training(level, outcome, when, day: day, calendar: calendar), outcome)
        case .steps:
            guard let goal = plan.stepsGoal, let steps, let outcome = FollowUp.steps(goal: goal, steps: steps) else { return nil }
            if outcome == .missed, goals.isLearning(.steps, on: checkedDay) { return nil }
            return (ReportText.steps(goal: goal, steps: steps, outcome, when, day: day, calendar: calendar), outcome)
        case .bedtime:
            return nil
        }
    }
}

/// The afternoon check-in: a nudge while a goal is behind but still reachable today, and silence otherwise.
public nonisolated enum CheckIn {
    public static let id = "afternoonCheckIn"
    /// How long before bedtime it comes: early enough for a walk or a session after work. Grada's choice.
    public static let beforeBedtime: TimeInterval = 6 * 3600
    /// The longest walk worth suggesting; with more steps to go, the goal waits for tomorrow. Grada's choice.
    static let longestWalkMinutes = 90

    /// Minutes of brisk walking for `left` steps; nil when there's nothing left or it's longer than worth suggesting.
    static func walkMinutes(left: Double) -> Int? {
        guard left > 0 else { return nil }
        let minutes = Int((left / Recommendations.stepsPerMinute).rounded(.up))
        return minutes <= longestWalkMinutes ? minutes : nil
    }

    /// Today's planned session if it hasn't happened yet, else the steps to the goal. Nil when nothing's left to nudge.
    public static func message(_ builder: SnapshotBuilder, dayPlans: any DayPlansStore,
                               defaults: UserDefaults = .standard) async throws -> String? {
        let calendar = builder.calendar
        let day = calendar.startOfDay(for: builder.now)
        let plan = await dayPlans.plan(for: day, calendar: calendar)
        let name = EnteredProfile.name(defaults: defaults)
        if let plan, plan.focus == .training, let level = plan.training, level == .moderate || level == .hard,
           plan.canNudgeTraining(in: builder.goals, on: day) {
            let workouts = try await builder.source.workouts(days: 1).filter { calendar.isDate($0.start, inSameDayAs: day) }
            if FollowUp.training(level, workouts: workouts, maxHeartRate: nil) == .missed {
                return ReportText.notification(.afternoon, name: name, ReportText.checkInTraining(level, day: day, calendar: calendar))
            }
        }
        guard !builder.goals.isLearning(.steps, on: day),
              let goal = plan?.stepsGoal ?? builder.goals.value(.steps, on: day),
              let steps = try await builder.source.daily(.steps, days: 1).last?.value,
              let left = GoalProgress.remaining(steps, goal: goal),
              let minutes = walkMinutes(left: left) else { return nil }
        return ReportText.notification(.afternoon, name: name,
                                       ReportText.checkInSteps(left: left, minutes: minutes, day: day, calendar: calendar))
    }
}
