import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

struct ReportTests {
    private let today = Date(timeIntervalSince1970: 1_794_787_200)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// One suite per test: Swift Testing runs tests in parallel, and a shared suite gets cleared mid-test.
    private func freshDefaults(_ name: String = #function) throws -> UserDefaults {
        let suite = "ReportTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @MainActor
    @Test func morningNotificationWaitsForTheWakeUp() {
        let wake = today.addingTimeInterval(7 * 3600)
        let early = today.addingTimeInterval(5 * 3600)
        #expect(ReportNotifier.morningAction(now: early, wake: wake, today: today, scheduledDay: nil) == .at(wake))
        #expect(ReportNotifier.morningAction(now: early, wake: wake, today: today, scheduledDay: today) == .at(wake),
                "Newer data replaces the pending report")
    }

    @MainActor
    @Test func morningNotificationAfterTheWakeUpIsSentOnce() {
        let wake = today.addingTimeInterval(7 * 3600)
        let late = today.addingTimeInterval(9 * 3600)
        let yesterday = today.addingTimeInterval(-86_400)
        #expect(ReportNotifier.morningAction(now: late, wake: wake, today: today, scheduledDay: yesterday) == .now)
        #expect(ReportNotifier.morningAction(now: late, wake: wake, today: today, scheduledDay: today) == .skip)
    }

    @MainActor
    @Test func eveningNotificationIsRescheduledUntilItsTime() {
        let time = today.addingTimeInterval(22 * 3600)
        #expect(ReportNotifier.eveningAction(now: today.addingTimeInterval(18 * 3600), at: time) == .at(time))
        #expect(ReportNotifier.eveningAction(now: today.addingTimeInterval(22.5 * 3600), at: time) == .skip)
    }

    /// Seconds, not a calendar minute: a wake-up at 07:00:40 seen at 07:00:20 must still come, 20 seconds later.
    @Test func notificationDelayKeepsTheSeconds() {
        let wake = today.addingTimeInterval(7 * 3600 + 40)
        #expect(ReportNotifier.delay(until: wake, now: today.addingTimeInterval(7 * 3600 + 20)) == 20)
        #expect(ReportNotifier.delay(until: wake, now: wake.addingTimeInterval(5)) == 1, "Never zero or negative")
    }

    @Test func turningTheMorningReportOffForgetsTodaysSchedule() throws {
        let defaults = try freshDefaults()
        defaults.set(today.timeIntervalSince1970, forKey: ReportNotification.morningScheduledDayKey)
        ReportNotification.withdraw(ReportNotification.eveningID, defaults: defaults)
        #expect(defaults.object(forKey: ReportNotification.morningScheduledDayKey) != nil, "The evening report leaves it")
        ReportNotification.withdraw(ReportNotification.morningID, defaults: defaults)
        #expect(defaults.object(forKey: ReportNotification.morningScheduledDayKey) == nil)
    }

    @Test func morningNotificationGreetsThenSaysHowTheNightWentAndTodaysFocus() {
        var report = DailyReport(kind: .morning, hasData: true, day: today, calendar: calendar)
        report.followUps = ["You reached 8,000 steps yesterday. 👏"]
        report.focus = TrainingPlan.recommendation(.easy, reason: "")
        #expect(report.morningStatus == .ordinary, "No Sleep Score: nothing to say about the night")
        report.snapshots[.sleepScore] = CardSnapshot(period: "Last Night", value: "85", tone: .good, rating: .good)
        #expect(report.morningStatus == .sleptWell)
        let body = report.notificationBody(name: "Oleg")
        #expect(body.hasPrefix("Morning, Oleg. "))
        #expect(body.hasSuffix(": Easy session, 30–40 minutes."), "Ends with today's focus")
        #expect(!body.contains("\n") && !body.contains("8,000"), "One sentence; Journal keeps the follow-ups")
        #expect(report.notificationBody(name: nil).hasPrefix("Good morning. "), "No name: a plain greeting")
        report.snapshots[.sleepScore] = CardSnapshot(period: "Last Night", value: "50", tone: .warning, rating: .poor)
        #expect(report.morningStatus == .poorNight)
        report.bodyWarning = true
        #expect(report.morningStatus == .bodyWarning, "A body warning comes first")
    }

    /// Today's reports with a focus, a follow-up and advice each, sharing Strain's.
    private func adviceReports() -> (morning: DailyReport, evening: DailyReport, strain: Recommendation) {
        let strain = Recommendations.load(ratio: 0.5)!
        var morning = DailyReport(kind: .morning, hasData: true, day: today, calendar: calendar)
        morning.followUps = ["You reached 8,000 steps yesterday. 👏"]
        morning.focus = Recommendations.stepsGoal(8000)
        morning.training = TrainingPlan.recommendation(.easy, reason: "")
        morning.recommendations = [strain]
        var evening = DailyReport(kind: .evening, hasData: true, day: today, calendar: calendar)
        evening.followUps = ["Steps goal reached today. 👏"]
        let bedtime = today.addingTimeInterval(22.75 * 3600), wake = today.addingTimeInterval(31 * 3600)
        evening.focus = Recommendations.bedtime(Bedtime.Plan(bedtime: bedtime, plannedWake: wake, wake: wake, usualBedtime: bedtime,
                                                             weekend: nil), calendar: calendar)
        evening.resourcesRecap = "What drained you today: stress."
        evening.tomorrow = "Tomorrow: 70 intensity minutes to go."
        evening.recommendations = [Recommendations.steps(today: 3000, goal: 8000), strain]
        return (morning, evening, strain)
    }

    @MainActor
    @Test func adviceBeforeTheEveningIsTheMorningsThenAllDay() {
        let (morning, evening, strain) = adviceReports()
        // The steps focus takes the Steps card's advice: the target and what's left, with the pace once (#282).
        #expect(ReportAdvice.rows(morning: morning, evening: evening) == [
            .followUp(morning.followUps[0], .morning),
            .recommendation(Recommendations.steps(today: 3000, goal: 8000), caption: "Today's Focus"),
            .recommendation(morning.training!, caption: "Training"),
            .recommendation(strain, caption: nil),
        ], "Strain's advice is listed once")
    }

    /// One walking row whatever the day's steps: before any data, under the target and past it (#282).
    @MainActor
    @Test func stepsFocusShowsOneWalkingRow() throws {
        var (morning, evening, strain) = adviceReports()
        for steps in [nil, 7999, 8000, 9500] as [Double?] {
            evening.recommendations = steps.map { [Recommendations.steps(today: $0, goal: 8000)] } ?? []
            let rows = ReportAdvice.rows(morning: morning, evening: evening)
            let walking = rows.filter {
                guard case .recommendation(let item, _) = $0 else { return false }
                return item.dailyOrder == 0
            }
            #expect(walking.count == 1, "\(String(describing: steps))")
            let expected = steps.map { Recommendations.steps(today: $0, goal: 8000) } ?? Recommendations.stepsGoal(8000)
            #expect(walking.first == .recommendation(expected, caption: "Today's Focus"))
            let paces = rows.filter {
                guard case .recommendation(let item, _) = $0 else { return false }
                return item.reason.contains("steps a minute")
            }
            #expect(paces.count <= 1, "The pace is explained once")
            #expect(rows.contains(.recommendation(morning.training!, caption: "Training")), "Training advice stays")
        }
        #expect(morning.focus == Recommendations.stepsGoal(8000), "The saved focus is untouched")

        // Training as the focus: the steps advice stays its own row below.
        morning.focus = TrainingPlan.recommendation(.hard, reason: "")
        morning.training = nil
        evening.recommendations = [Recommendations.steps(today: 3000, goal: 8000)]
        #expect(ReportAdvice.rows(morning: morning, evening: evening) == [
            .followUp(morning.followUps[0], .morning),
            .recommendation(morning.focus!, caption: "Today's Focus"),
            .recommendation(Recommendations.steps(today: 3000, goal: 8000), caption: nil),
            .recommendation(strain, caption: nil),
        ])
    }

    @MainActor
    @Test func adviceFromTheEveningIsTheEveningsThenAllDay() {
        var (morning, evening, strain) = adviceReports()
        evening.isEvening = true
        #expect(ReportAdvice.rows(morning: morning, evening: evening) == [
            .followUp(evening.followUps[0], .evening),
            .recommendation(evening.focus!, caption: "Tonight"),
            .resources(evening.resourcesRecap!),
            .tomorrow(evening.tomorrow!),
            .recommendation(Recommendations.steps(today: 3000, goal: 8000), caption: nil),
            .recommendation(strain, caption: nil),
        ])
    }

    @MainActor
    @Test func pastDaysHaveNoAdvice() {
        let morning = DailyReport(kind: .morning, hasData: true, day: today, calendar: calendar)
        let evening = DailyReport(kind: .evening, hasData: true, day: today, calendar: calendar)
        #expect(ReportAdvice.rows(morning: morning, evening: evening).isEmpty)
        #expect(ReportAdvice.rows(morning: nil, evening: nil).isEmpty, "Nothing while loading")
    }

    @Test func eveningNotificationEndsWithTonightsBedtime() {
        var report = DailyReport(kind: .evening, hasData: true, day: today, calendar: calendar)
        #expect(report.notificationBody(name: nil) == "Good evening. Your report is ready in Journal.", "Never an empty notification")
        report.followUps = ["Steps goal reached today. 👏"]
        report.focusOutcome = .followed
        let bedtime = today.addingTimeInterval(22 * 3600 + 45 * 60)
        report.bedtime = bedtime
        let body = report.notificationBody(name: "Oleg")
        #expect(body.hasPrefix("Evening, Oleg. "))
        #expect(body.contains("bed by \(bedtime.formatted(date: .omitted, time: .shortened))"))
        #expect(!body.contains("\n") && !body.contains("👏"), "One sentence; Journal keeps the follow-up")
        #expect(ReportText.eveningNotification(.followed, bedtime: bedtime, day: today, calendar: calendar)
                != ReportText.eveningNotification(.missed, bedtime: bedtime, day: today, calendar: calendar), "Says how the focus went")
    }

    @Test func notificationNameComesFromProfileWithoutSpaces() throws {
        let defaults = try freshDefaults()
        #expect(EnteredProfile.name(defaults: defaults) == nil)
        defaults.set("   ", forKey: EnteredProfile.nameKey)
        #expect(EnteredProfile.name(defaults: defaults) == nil, "Only spaces: no name")
        defaults.set(" Oleg ", forKey: EnteredProfile.nameKey)
        #expect(EnteredProfile.name(defaults: defaults) == "Oleg")
        #expect(ReportText.notification(.afternoon, name: "Oleg", "Just 2,400 steps to go.") == "Afternoon, Oleg. Just 2,400 steps to go.")
    }

    @MainActor
    @Test func sampleDataHasBothReports() async throws {
        let defaults = try freshDefaults()
        let dayPlans = InMemoryDayPlans()
        var builder = SnapshotBuilder(source: SampleDataSource())
        let start = builder.calendar.startOfDay(for: builder.now)
        builder.goals = GoalHistory([GoalEntry(metric: .intensityMinutes, value: 150, effectiveFrom: start, reason: .preset)])
        let morning = try await DailyReport.load(.morning, builder, dayPlans: dayPlans, defaults: defaults)
        #expect(morning.hasData)
        #expect(morning.snapshots[.sleepDuration]?.value != nil)
        #expect(morning.focus != nil, "Today's focus")
        // As for the notification, so the follow-up doesn't depend on the time of day the test runs.
        let evening = try await DailyReport.load(.evening, builder, dayPlans: dayPlans, defaults: defaults, forNotification: true)
        #expect(evening.snapshots[.steps]?.value != nil)
        #expect(!evening.recommendations.contains { $0.text.hasPrefix("Go to bed by") }, "The bedtime is the focus, not listed again")
        let readiness = try #require(morning.snapshots[.trainingReadiness]?.recommendation)
        let intensity = try #require(evening.snapshots[.intensityMinutes]?.recommendation)
        #expect(!morning.recommendations.contains(readiness) && !evening.recommendations.contains(intensity),
                "The reports say the session and the week's minutes themselves")
        #expect(evening.focus?.text.hasPrefix("Go to bed by") == true, "Tonight's bedtime is the evening's focus")
        #expect(evening.followUps.count == 1, "The evening checks in on this morning's focus")
        #expect(evening.tomorrow != nil)
        let saved = try #require(dayPlans.plan(for: Calendar.current.startOfDay(for: .now), calendar: .current))
        #expect(saved.focus != nil && saved.training != nil && saved.bedtime != nil, "Saved for tomorrow's follow-up")
    }

    /// The saved plan holds what decided the training, and its sentence is worded when shown (#320).
    @MainActor
    @Test func theSavedTrainingReasonIsWordedWhenShown() async throws {
        let defaults = try freshDefaults()
        let builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        func reason(of plan: DayPlan?) async throws -> (shown: String?, saved: DayPlan?) {
            let dayPlans = InMemoryDayPlans()
            if let plan { dayPlans.saveMorning(plan, for: day, goals: GoalHistory(), calendar: builder.calendar) }
            let report = try await DailyReport.load(.morning, builder, dayPlans: dayPlans, defaults: defaults)
            return ((report.training ?? report.focus)?.reason, dayPlans.plan(for: day, calendar: builder.calendar))
        }
        let new = try await reason(of: nil)
        #expect(new.saved?.trainingBasis != nil && new.saved?.trainingReason == nil, "No finished text is saved")
        #expect(new.shown == new.saved?.trainingReasonText)
        let hard = DayPlan(focus: .training, training: .hard, trainingBasis: .workoutsBehind(done: 1, goal: 3))
        #expect(try await reason(of: hard).shown == "Training readiness is high. 1 of 3 workouts in the last 7 days.")
        let earlier = DayPlan(focus: .training, training: .easy, trainingReason: "Saved by an earlier version.")
        #expect(try await reason(of: earlier).shown == "Saved by an earlier version.")
    }

    /// The goal raised or lowered after the morning's steps focus was saved, with today's total between the two: the
    /// walking row counts toward the saved target, as the focus's follow-up does, and stays one row (#282).
    @MainActor
    @Test(arguments: [(saved: -500.0, current: 1_000.0), (saved: 500.0, current: -1_000.0)])
    func walkingAdviceFollowsTheSavedFocusTarget(saved: Double, current: Double) async throws {
        // A store per case: the cases run in parallel, and a shared one let each wipe the other's saved plan on CI.
        let defaults = try freshDefaults("\(#function).\(saved)")
        let dayPlans = InMemoryDayPlans()
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        let steps = try #require(try await builder.source.daily(.steps, days: 1).last?.value)
        dayPlans.saveMorning(DayPlan(focus: .steps, training: .easy, stepsGoal: steps + saved),
                             for: day, goals: GoalHistory(), calendar: builder.calendar)
        builder.goals = GoalHistory([GoalEntry(metric: .steps, value: steps + current, effectiveFrom: day, reason: .edit)])

        let morning = try await DailyReport.load(.morning, builder, dayPlans: dayPlans, defaults: defaults)
        let evening = try await DailyReport.load(.evening, builder, dayPlans: dayPlans, defaults: defaults, forNotification: true)
        let expected = Recommendations.steps(today: steps, goal: steps + saved)
        #expect(morning.focus == Recommendations.stepsGoal(steps + saved), "The saved focus is untouched")
        // The Steps card's advice comes with the evening report; the morning's is the focus alone.
        #expect(evening.recommendations.filter { $0.dailyOrder == Recommendations.stepsOrder } == [expected])
        #expect(!morning.recommendations.contains { $0.dailyOrder == Recommendations.stepsOrder })
        #expect(evening.focusOutcome == (saved < 0 ? .followed : .missed), "Judged against the same target")
        let walking = ReportAdvice.rows(morning: morning, evening: evening).filter {
            guard case .recommendation(let item, _) = $0 else { return false }
            return item.dailyOrder == Recommendations.stepsOrder
        }
        #expect(walking == [.recommendation(expected, caption: "Today's Focus")])
    }

    @MainActor
    @Test func learningGoalsKeepProgressAndBedtimeWithoutCatchUpAdvice() async throws {
        let defaults = try freshDefaults()
        let dayPlans = InMemoryDayPlans()
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        builder.goals = GoalHistory(GoalMetric.allCases.map {
            GoalEntry(metric: $0, value: $0.startingValue, effectiveFrom: day, reason: .learning)
        })
        let checkInSteps = try #require(try await builder.source.daily(.steps, days: 1).last?.value)
        let reportSteps = try #require(try await builder.source.daily(.steps, days: 2).last?.value)
        let steps = max(checkInSteps, reportSteps)
        dayPlans.saveMorning(DayPlan(focus: .steps, stepsGoal: steps + 1000),
                             for: day, goals: GoalHistory(), calendar: builder.calendar)

        var established = builder
        established.goals = GoalHistory([GoalEntry(metric: .steps, value: steps + 1000, effectiveFrom: day, reason: .edit)])
        #expect(try await CheckIn.message(established, dayPlans: dayPlans, defaults: defaults) != nil)
        #expect(try await CheckIn.message(builder, dayPlans: dayPlans, defaults: defaults) == nil)
        let evening = try await DailyReport.load(.evening, builder, dayPlans: dayPlans, defaults: defaults, forNotification: true)
        #expect(evening.snapshots[.steps]?.isGoalLearning == true)
        #expect(evening.snapshots[.steps]?.comparison?.hasSuffix("Learning") == true)
        #expect(evening.snapshots[.intensityMinutes]?.value != nil)
        #expect(evening.followUps.isEmpty && evening.tomorrow == nil)
        #expect(evening.bedtime != nil)
        #expect(evening.focus?.reason.contains("paying it back") == false)

        let morning = try await DailyReport.load(.morning, builder, dayPlans: dayPlans, defaults: defaults)
        #expect(morning.focus?.text.hasPrefix("Reach") == false)
        #expect(morning.snapshots[.sleepDuration]?.isGoalLearning == true)
        let suggestion = try await builder.trainingSuggestion(warning: nil)
        #expect(suggestion.weeklyGoal == nil && suggestion.level != .hard)
    }

    @MainActor
    @Test func historicalLearningMissesStaySuppressedAfterCalibration() async throws {
        let defaults = try freshDefaults()
        let dayPlans = InMemoryDayPlans()
        var builder = SnapshotBuilder(source: SampleDataSource())
        let day = builder.calendar.startOfDay(for: builder.now)
        let yesterday = builder.calendar.dayStart(byAdding: -1, to: day)
        builder.goals = GoalHistory([GoalMetric.steps, .sleep].flatMap {
            [GoalEntry(metric: $0, value: $0.startingValue, effectiveFrom: yesterday, reason: .learning),
             GoalEntry(metric: $0, value: $0.startingValue, effectiveFrom: day, reason: .calibrated)]
        })
        dayPlans.saveMorning(DayPlan(focus: .steps, stepsGoal: 30_000), for: yesterday,
                             goals: GoalHistory(), calendar: builder.calendar)
        dayPlans.saveBedtime(yesterday, for: yesterday, calendar: builder.calendar)
        let morning = try await DailyReport.load(.morning, builder, dayPlans: dayPlans, defaults: defaults)
        #expect(morning.followUps.isEmpty)
        #expect(morning.focusOutcome == nil)
    }

    /// Past days' reports are kept until the data, goals or day change; today's are always rebuilt (#257).
    @MainActor
    @Test func journalKeepsPastDaysReports() async throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let past = calendar.date(byAdding: .day, value: -3, to: today)!
        let source = SampleDataSource()
        let dayPlans = InMemoryDayPlans()
        let cache = ReportCache()
        let inputs = ReportCache.Inputs(revision: 1, goals: GoalHistory(), today: today)

        let first = try await cache.report(.evening, day: past, inputs: inputs, source: source, dayPlans: dayPlans, calendar: calendar)
        #expect(first.hasData && first.snapshots[.steps]?.value != nil)
        let kept = try await cache.report(.evening, day: past, inputs: inputs, source: source, dayPlans: dayPlans, calendar: calendar)
        #expect(cache.builds == 1, "The same day again is kept")
        #expect(kept.snapshots[.steps]?.value == first.snapshots[.steps]?.value)
        _ = try await cache.report(.morning, day: past, inputs: inputs, source: source, dayPlans: dayPlans, calendar: calendar)
        #expect(cache.builds == 2, "Each report is kept on its own")

        let imported = ReportCache.Inputs(revision: 2, goals: GoalHistory(), today: today)
        _ = try await cache.report(.evening, day: past, inputs: imported, source: source, dayPlans: dayPlans, calendar: calendar)
        #expect(cache.builds == 3, "New Health data rebuilds it")
        let nextDay = ReportCache.Inputs(revision: 2, goals: GoalHistory(), today: calendar.date(byAdding: .day, value: 1, to: today)!)
        _ = try await cache.report(.evening, day: past, inputs: nextDay, source: source, dayPlans: dayPlans, calendar: calendar)
        #expect(cache.builds == 4, "So does a new day")
    }

    /// The Sleep Need card asks for 7 nights and the evening report for 1; both must see the same debt (#220).
    @MainActor
    @Test func sampleSleepDebtDoesNotDependOnTheNightsAskedFor() async throws {
        let source = SampleDataSource()
        let short = try await source.sleepNights(days: 14), long = try await source.sleepNights(days: 20)
        #expect(short.map(\.asleep) == long.suffix(14).map(\.asleep))
        let builder = SnapshotBuilder(source: source)
        let card = try #require(try await builder.sleepDebt(7)?.last?.debt)
        let evening = try #require(try await builder.sleepDebt(1)?.last?.debt)
        #expect(card == evening)
    }

    /// Sample data's readiness depends on the weekday and the time of day (today's run ends at 07:45), so the test checks
    /// both directions rather than requiring one rating, which failed on days it was Poor (#264).
    @MainActor
    @Test func trainingSuggestionAgreesWithTheReadinessCard() async throws {
        let builder = SnapshotBuilder(source: SampleDataSource())
        let card = try #require(try await builder.scores.readinessDays(7).last?.result)
        let morning = try await DailyReport.load(.morning, builder, dayPlans: InMemoryDayPlans(), defaults: try freshDefaults())
        let training = try #require(morning.training ?? morning.focus)
        // Whatever the rating, the morning suggests the session the Training Readiness card advises.
        let advice = try await builder.trainingRecommendation()
        #expect(training.symbol == advice.symbol)
        #expect(training.reason == advice.reason)
        if card.rating == .poor {
            let calm = [TrainingPlan.Level.rest, .easy].map(\.symbol)
            #expect(calm.contains(training.symbol), "Low readiness never suggests moderate or hard training")
        } else {
            #expect(!training.reason.hasPrefix("Training readiness is low"))
        }
    }

    @MainActor
    @Test func morningFollowsUpOnYesterdaysPlan() async throws {
        let defaults = try freshDefaults()
        let dayPlans = InMemoryDayPlans()
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        dayPlans.saveMorning(DayPlan(focus: .steps, training: .easy, stepsGoal: 1), for: yesterday,
                             goals: GoalHistory(), calendar: calendar)
        let morning = try await DailyReport.load(.morning, SnapshotBuilder(source: SampleDataSource()), dayPlans: dayPlans, defaults: defaults)
        #expect(morning.focusOutcome == .followed, "Sample data walks more than 1 step a day")
        #expect(morning.followUps.first?.lowercased().contains("steps") == true, "The focus comes first")
    }

    @Test func wakeUpPrefersOwnTimeThenUsualThenDefault() throws {
        let defaults = try freshDefaults()
        let usual = today.addingTimeInterval(6.5 * 3600)
        #expect(SleepSchedule.wake(on: today, usual: usual, defaults: defaults, calendar: calendar) == usual)
        #expect(SleepSchedule.wake(on: today, usual: nil, defaults: defaults, calendar: calendar)
                == today.addingTimeInterval(7 * 3600), "7:00 until there are enough nights")

        defaults.set(false, forKey: SleepSchedule.usesUsualTimesKey)
        defaults.set(5 * 60 + 45, forKey: SleepSchedule.wakeMinutesKey)
        #expect(SleepSchedule.wake(on: today, usual: usual, defaults: defaults, calendar: calendar)
                == today.addingTimeInterval(5.75 * 3600))
    }

    /// On the days clocks change, times stay on the clock rather than shifting an hour (#156).
    @Test func scheduleTimesKeepTheClockTimeWhenClocksChange() throws {
        let defaults = try freshDefaults()
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        for date in [DateComponents(year: 2026, month: 3, day: 29), DateComponents(year: 2026, month: 10, day: 25)] {
            let day = berlin.date(from: date)!
            let wake = SleepSchedule.wake(on: day, usual: nil, defaults: defaults, calendar: berlin)
            let bedtime = SleepSchedule.bedtime(on: day, usual: nil, defaults: defaults, calendar: berlin)
            #expect(berlin.dateComponents([.hour, .minute], from: wake) == DateComponents(hour: 7, minute: 0))
            #expect(berlin.dateComponents([.hour, .minute], from: bedtime) == DateComponents(hour: 23, minute: 0))
        }
    }

    @Test func ownBedtimeAfterMidnightIsTheNextDay() throws {
        let defaults = try freshDefaults()
        #expect(SleepSchedule.bedtime(on: today, usual: nil, defaults: defaults, calendar: calendar)
                == today.addingTimeInterval(23 * 3600), "23:00 until there are enough nights")

        defaults.set(false, forKey: SleepSchedule.usesUsualTimesKey)
        defaults.set(30, forKey: SleepSchedule.bedtimeMinutesKey)
        #expect(SleepSchedule.bedtime(on: today, usual: nil, defaults: defaults, calendar: calendar)
                == today.addingTimeInterval(24.5 * 3600))
        #expect(SleepSchedule.windDown(defaults) == 3600, "An hour unless chosen")
    }
}
