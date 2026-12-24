import Foundation
import GradaDomain

nonisolated extension Recommendation {
    public var text: String {
        switch self {
        case .stepsGoalReached:
            String(localized: "Steps goal reached", bundle: .module)
        case let .stepsLeft(_, _, minutes):
            minutes == 1 ? String(localized: "Walk about 1 more minute", bundle: .module) : String(localized: "Walk about \(minutes) more minutes", bundle: .module)
        case let .stepsGoal(goal):
            String(localized: "Reach \(whole(goal)) steps", bundle: .module)
        case .intensityGoalReached:
            String(localized: "Weekly goal reached", bundle: .module)
        case let .intensityMinutesLeft(left, _, _):
            left == 1 ? String(localized: "Get about 1 more intensity minute", bundle: .module)
                : String(localized: "Get about \(left) more intensity minutes", bundle: .module)
        case .irregularSleep:
            String(localized: "Keep a regular sleep schedule", bundle: .module)
        case .restingHeartRateHigh:
            String(localized: "Take it easy today", bundle: .module)
        case .hrvLow:
            String(localized: "Keep training easy", bundle: .module)
        case let .loadHigh(ratio):
            Strain.level(ratio) == .veryHigh ? String(localized: "Ease off for a few days", bundle: .module) : String(localized: "Hold your load steady", bundle: .module)
        case .loadLow:
            String(localized: "Build back up gradually", bundle: .module)
        case .monotonousLoad:
            String(localized: "Mix hard and easy days", bundle: .module)
        case let .bedtime(plan, _):
            String(localized: "Go to bed by \(time(plan.bedtime))", bundle: .module)
        case let .training(level, _):
            level.text
        }
    }

    public var reason: String {
        switch self {
        case let .stepsGoalReached(today, goal, over?):
            String(localized: "\(whole(today)) steps today, \(whole(over)) over your goal of \(whole(goal)).", bundle: .module)
        case let .stepsGoalReached(today, _, nil):
            String(localized: "\(whole(today)) steps today, right on your goal.", bundle: .module)
        case let .stepsLeft(left, goal, _):
            String(localized: "\(whole(left)) steps to today's goal of \(whole(goal)). A brisk walk is about \(whole(stepsPerMinute)) steps a minute.", bundle: .module)
        case .stepsGoal:
            String(localized: "Your daily goal. A brisk walk is about \(whole(stepsPerMinute)) steps a minute.", bundle: .module)
        case let .intensityGoalReached(total, target):
            week(total, of: target)
        case let .intensityMinutesLeft(_, total, target):
            "\(week(total, of: target)) \(String(localized: "Each brisk minute counts once, and each vigorous minute, like running, counts twice.", bundle: .module))"
        case let .irregularSleep(index):
            String(localized: "Your sleep consistency of \(whole(index)) is lower than in most adults. Go to bed and get up at the same times every day, weekends included.", bundle: .module)
        case let .restingHeartRateHigh(value, normal):
            String(localized: "Resting heart rate \(whole(value)) bpm is above your normal \(whole(normal.lowerBound))–\(whole(normal.upperBound)). It rises with illness, stress, alcohol and too little recovery.", bundle: .module)
        case .hrvLow:
            String(localized: "Your 7-night HRV is well below your baseline. HRV-guided training switches to easy days when it drops this far.", bundle: .module)
        case let .loadHigh(ratio), let .loadLow(ratio):
            loadReason(ratio)
        case let .monotonousLoad(monotony):
            String(localized: "Your load has barely changed over the last 7 days (monotony \(monotony.formatted(.number.precision(.fractionLength(1)))), above \(Strain.highMonotony.formatted())). Athletes fell ill most often after hard weeks with too few easy days, so make some days easier and others harder.", bundle: .module)
        case let .bedtime(plan, lowestRiskOnset):
            bedtimeReason(plan, lowestRiskOnset: lowestRiskOnset)
        case let .training(_, reason):
            reason
        }
    }

    /// Whether both show the same words. Two built at different times can differ in digits that aren't shown, e.g. a
    /// load ratio of 1.41 and 1.42, and a list must still give them once.
    func readsSame(as other: Recommendation) -> Bool {
        text == other.text && reason == other.reason
    }

    private var stepsPerMinute: Double { Recommendations.stepsPerMinute }

    private func week(_ total: Double, of target: Double) -> String {
        String(localized: "\(whole(total)) of \(whole(target)) intensity minutes in the last 7 days.", bundle: .module)
    }

    private func loadReason(_ ratio: Double) -> String {
        let shown = ratio.formatted(.number.precision(.fractionLength(1)))
        let sweetSpot = "\(Strain.sweetSpot.lowerBound.formatted())–\(Strain.sweetSpot.upperBound.formatted())"
        return String(localized: "This week's load is \(shown)× your 4-week average. Athletes had the fewest injuries when it stayed at \(sweetSpot)×.", bundle: .module)
    }

    /// The sleep the bedtime leaves before the planned wake-up, then any debt payback and the note on late bedtimes.
    private func bedtimeReason(_ plan: Bedtime.Plan, lowestRiskOnset: DateInterval?) -> String {
        let sleep = DurationText.hoursMinutes(plan.plannedWake.timeIntervalSince(plan.bedtime))
        let wake = time(plan.plannedWake)
        var reason = switch plan.weekend {
        case true?: String(localized: "That leaves \(sleep) of sleep before \(wake) on the weekend, at most an hour after your usual weekday wake-up.", bundle: .module)
        case false?: String(localized: "That leaves \(sleep) of sleep before your usual weekday wake-up at \(wake).", bundle: .module)
        case nil: String(localized: "That leaves \(sleep) of sleep before your usual wake-up at \(wake).", bundle: .module)
        }
        if plan.payback > 0 {
            reason += " " + String(localized: "It includes \(DurationText.hoursMinutes(plan.payback)) toward your \(DurationText.hoursMinutes(plan.debt)) of sleep debt; paying it back takes several nights.", bundle: .module)
        }
        if let lowestRiskOnset {
            let early = time(lowestRiskOnset.start), late = time(lowestRiskOnset.end)
            reason += " " + String(localized: "In a large study, falling asleep between \(early) and \(late) went with the lowest heart disease risk, and after midnight with the highest.", bundle: .module)
        }
        return reason
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func whole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}
