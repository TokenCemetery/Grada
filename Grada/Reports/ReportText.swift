import Foundation
import GradaDomain

/// The reports' sentences, written like a friend's: praise when advice was followed, a calm next step when it
/// wasn't, never a verdict. Each situation has a few versions, so the wording changes from day to day but
/// stays the same all day, however often a report is rebuilt.
nonisolated enum ReportText {
    /// Whether a sentence looks back on yesterday (morning) or on the day so far (evening).
    enum When {
        case yesterday, today
    }

    static func pick(_ options: [String], day: Date, calendar: Calendar) -> String {
        let index = calendar.ordinality(of: .day, in: .era, for: day) ?? 0
        return options[index % options.count]
    }

    static func training(_ level: TrainingPlan.Level, _ outcome: FollowUp.Outcome, _ when: When,
                         day: Date, calendar: Calendar) -> String {
        let options: [String] = switch (level, outcome, when) {
        case (.rest, .followed, .yesterday), (.easy, .followed, .yesterday):
            [String(localized: "You kept yesterday easy, just what your body asked for."),
             String(localized: "Yesterday stayed easy. Good call.")]
        case (.rest, .missed, .yesterday), (.easy, .missed, .yesterday):
            [String(localized: "Yesterday turned out harder than planned. No worries, just listen to your body today."),
             String(localized: "Yesterday was harder than suggested. Today's plan takes it into account.")]
        case (.moderate, .followed, .yesterday), (.hard, .followed, .yesterday):
            [String(localized: "You got your workout in yesterday. Nice work! 💪"),
             String(localized: "Workout done yesterday. Well done!")]
        case (.moderate, .missed, .yesterday), (.hard, .missed, .yesterday):
            [String(localized: "No workout yesterday, and that's okay. Today is a fresh chance."),
             String(localized: "Yesterday's workout didn't happen. Today's plan has you covered.")]
        case (.rest, .followed, .today), (.easy, .followed, .today):
            [String(localized: "You kept it easy today, just as planned."),
             String(localized: "An easy day, as your body asked. Nicely done.")]
        case (.rest, .missed, .today), (.easy, .missed, .today):
            [String(localized: "Today turned out harder than planned. A good night's sleep is the best recovery now."),
             String(localized: "A harder day than suggested. Tonight's sleep will help you bounce back.")]
        case (.moderate, .followed, .today), (.hard, .followed, .today):
            [String(localized: "Workout done today. 💪 You've earned a good rest tonight."),
             String(localized: "You got today's workout in. Great job!")]
        case (.moderate, .missed, .today), (.hard, .missed, .today):
            [String(localized: "No workout today, and that's fine. Tomorrow works too."),
             String(localized: "Today's workout didn't fit in. Rest well, and tomorrow is another chance.")]
        }
        return pick(options, day: day, calendar: calendar)
    }

    static func steps(goal: Double, steps: Double, _ outcome: FollowUp.Outcome, _ when: When,
                      day: Date, calendar: Calendar) -> String {
        let (goalText, stepsText, leftText) = (whole(goal), whole(steps), whole(GoalProgress.remaining(steps, goal: goal) ?? 0))
        let options: [String] = switch (outcome, when) {
        case (.followed, .yesterday):
            [String(localized: "You reached \(goalText) steps yesterday. 👏"),
             String(localized: "Steps goal done yesterday, \(stepsText) in total. Nice!")]
        case (.missed, .yesterday):
            [String(localized: "Yesterday ended at \(stepsText) of \(goalText) steps. An early walk today gets you ahead."),
             String(localized: "\(leftText) steps short yesterday. A short walk this morning makes today easier.")]
        case (.followed, .today):
            [String(localized: "Steps goal reached today. 👏"),
             String(localized: "\(stepsText) steps today, goal done. Nice!")]
        case (.missed, .today):
            [String(localized: "\(leftText) steps short of your goal today. Tomorrow's another go."),
             String(localized: "\(stepsText) of \(goalText) steps today. Every bit counts; tomorrow's a fresh start.")]
        }
        return pick(options, day: day, calendar: calendar)
    }

    /// Last night against the bedtime the evening report gave.
    static func bedtime(actual: Date, _ outcome: FollowUp.Outcome, sleptWell: Bool, day: Date, calendar: Calendar) -> String {
        let time = actual.formatted(date: .omitted, time: .shortened)
        switch outcome {
        case .followed:
            let line = pick([String(localized: "You were in bed by \(time), right on plan. 🌙"),
                             String(localized: "In bed by \(time) last night. Nice early night.")], day: day, calendar: calendar)
            return sleptWell ? line + " " + String(localized: "Your sleep score shows it.") : line
        case .missed:
            return pick([String(localized: "Later night than planned (\(time)). An earlier night tonight will help you catch up."),
                         String(localized: "Bedtime slipped to \(time) last night. Tonight is a fresh chance.")], day: day, calendar: calendar)
        }
    }

    /// When a notification comes, for its greeting.
    enum Moment {
        case morning, afternoon, evening
    }

    /// How last night left the user, for the morning notification.
    enum MorningStatus {
        case bodyWarning, sleptWell, poorNight, ordinary
    }

    /// A notification's body: a greeting, by name when the user gave one, then one sentence. Notifications have no
    /// title, so iOS shows the app's name above, like a message from a friend (#221). Whole sentences only, so
    /// translations never have to glue fragments together.
    static func notification(_ moment: Moment, name: String?, _ sentence: String) -> String {
        let greeting = switch (moment, name) {
        case (.morning, let name?): String(localized: "Morning, \(name).", comment: "Notification greeting with the user's first name")
        case (.afternoon, let name?): String(localized: "Afternoon, \(name).", comment: "Notification greeting with the user's first name")
        case (.evening, let name?): String(localized: "Evening, \(name).", comment: "Notification greeting with the user's first name")
        case (.morning, nil): String(localized: "Good morning.")
        case (.afternoon, nil): String(localized: "Good afternoon.")
        case (.evening, nil): String(localized: "Good evening.")
        }
        return greeting + " " + sentence
    }

    static func morningNotification(_ status: MorningStatus, focus: Recommendation, day: Date, calendar: Calendar) -> String {
        let focus = focus.text
        let options: [String] = switch status {
        case .bodyWarning:
            [String(localized: "Your body's asking for a gentle day, so today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes"),
             String(localized: "Your body's still recovering, so keep it light today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes")]
        case .sleptWell:
            [String(localized: "You slept well and you're ready for the day: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes"),
             String(localized: "Good night's sleep behind you, so today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes")]
        case .poorNight:
            [String(localized: "Rough night, so go easy on yourself today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes"),
             String(localized: "Not your best night, but one thing still fits today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes")]
        case .ordinary:
            [String(localized: "Here's the one thing for today: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes"),
             String(localized: "A steady day ahead, and the one thing that matters: \(focus).", comment: "Morning notification; the end is today's focus, e.g. Easy session, 30–40 minutes")]
        }
        return pick(options, day: day, calendar: calendar)
    }

    /// How today's focus went, nil without one to follow up, then tonight's bedtime.
    static func eveningNotification(_ outcome: FollowUp.Outcome?, bedtime: Date, day: Date, calendar: Calendar) -> String {
        let time = bedtime.formatted(date: .omitted, time: .shortened)
        let options: [String] = switch outcome {
        case .followed?:
            [String(localized: "You did what today needed, so bed by \(time) wraps it up nicely."),
             String(localized: "Today's plan is done; bed by \(time) sets up tomorrow.")]
        case .missed?:
            [String(localized: "Today didn't go to plan, and that's fine; bed by \(time) gives tomorrow a fresh start."),
             String(localized: "Not every day goes to plan; bed by \(time) is the best next step.")]
        case nil:
            [String(localized: "Time to wind down; bed by \(time) sets up tomorrow."),
             String(localized: "The day's nearly done; bed by \(time) keeps you on track.")]
        }
        return pick(options, day: day, calendar: calendar)
    }

    static func checkInSteps(left: Double, minutes: Int, day: Date, calendar: Calendar) -> String {
        let leftText = whole(left)
        return pick([String(localized: "Just \(leftText) steps to go; a \(minutes)-minute walk gets you there."),
                     String(localized: "You're \(leftText) steps from your goal, a \(minutes)-minute walk away.")], day: day, calendar: calendar)
    }

    static func checkInTraining(_ level: TrainingPlan.Level, day: Date, calendar: Calendar) -> String {
        pick([String(localized: "There's still time for today's session: \(level.text)."),
              String(localized: "Today's session is still ahead, and there's time for it: \(level.text).")], day: day, calendar: calendar)
    }

    /// What drained and what restored Resources today, the two biggest of each. Nil when nothing moved it.
    static func resources(_ amounts: [Resources.Cause: Double]) -> String? {
        let percent = { (value: Double) in value.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always())) + "%" }
        let named = { (items: ArraySlice<(key: Resources.Cause, value: Double)>) in
            items.map { "\($0.key.title) (\(percent($0.value)))" }.formatted(.list(type: .and))
        }
        let drains = amounts.filter { $0.value <= -1 }.sorted { $0.value < $1.value }.prefix(2)
        let gains = amounts.filter { $0.value >= 1 }.sorted { $0.value > $1.value }.prefix(2)
        switch (drains.isEmpty, gains.isEmpty) {
        case (false, false): return String(localized: "What drained you today: \(named(drains)). What recharged you: \(named(gains)).")
        case (false, true): return String(localized: "What drained you today: \(named(drains)).")
        case (true, false): return String(localized: "What recharged you today: \(named(gains)).")
        case (true, true): return nil
        }
    }

    /// What the week still needs, as a look at tomorrow. Nil without a workouts goal or intensity minutes to go on.
    static func tomorrow(workouts: Int, workoutsGoal: Double?, intensityMinutes: Double?, intensityGoal: Double?) -> String? {
        if let goal = workoutsGoal, Double(workouts) < goal {
            let left = Int((goal - Double(workouts)).rounded(.up))
            return left == 1
                ? String(localized: "Tomorrow: your week still needs 1 more workout. A good night tonight sets it up.")
                : String(localized: "Tomorrow: your week still needs \(left) more workouts. A good night tonight sets them up.")
        }
        if let minutes = intensityMinutes, let goal = intensityGoal, let left = GoalProgress.remaining(minutes, goal: goal) {
            return String(localized: "Tomorrow: your week still needs \(whole(left)) intensity minutes. A good night tonight sets them up.")
        }
        guard workoutsGoal != nil || (intensityMinutes != nil && intensityGoal != nil) else { return nil }
        return String(localized: "Tomorrow: your week's training goals are met, so it can be whatever feels right.")
    }

    private static func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}
