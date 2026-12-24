import Foundation
import GradaDomain

/// Turns raw Apple Health data into card snapshots. All calculations run on the device.
public nonisolated struct SnapshotBuilder: Sendable {
    let source: HealthDataSource
    var calendar: Calendar = .current { didSet { memo = ReadCache() } }
    public var now: Date = .now { didSet { memo = ReadCache() } }
    var usesMetric: Bool = Units.usesMetric
    /// The user's goals; cards for goal metrics compare with the goal in effect on the shown day.
    public var goals = GoalHistory() { didSet { memo = ReadCache() } }
    /// Days worked out once and shared by every card asking for them: the morning report worked out sleep, recovery
    /// and strain three times over for Training Readiness alone (#258). Starts empty again when the inputs above change.
    var memo = ReadCache()

    public init(source: HealthDataSource, calendar: Calendar = .current, now: Date = .now,
                usesMetric: Bool = Units.usesMetric, goals: GoalHistory = GoalHistory(),
                memo: ReadCache = ReadCache()) {
        self.source = source
        self.calendar = calendar
        self.now = now
        self.usesMetric = usesMetric
        self.goals = goals
        self.memo = memo
    }

    /// History used for personal normal ranges.
    static let baselineNights = DailyScores.baselineNights
    let baselineDays = SnapshotBuilder.baselineNights

    /// The scores behind the cards, sharing the builder's memo.
    var scores: DailyScores { DailyScores(source: source, calendar: calendar, now: now, goals: goals, memo: memo) }

    /// Cards with a single variant ignore `variant`. `@concurrent`, so reading and scoring never run on the main actor.
    @concurrent public func snapshot(for kind: CardKind, variant: CardVariant = .current) async throws -> CardSnapshot {
        switch kind {
        case .healthStatus: try await healthStatus()
        case .recovery: try await recovery(variant)
        case .resources: try await resources()
        case .healthAge: try await healthAge()
        case .sleepNeed: try await sleepNeed()
        case .sleepConsistency: try await sleepConsistency()
        case .sleepScore: try await sleepScore()
        case .racePredictor: try await racePredictor()
        case .trainingReadiness: try await trainingReadiness()
        case .loadFocus: try await loadFocus()
        case .heartRate: try await heartRate()
        case .sleepDuration: try await sleep(withStages: false, variant)
        case .sleepStages: try await sleep(withStages: true, .current)
        case .restingHeartRate: try await vital(.restingHeartRate, variant)
        case .hrv: try await vital(.hrv, variant)
        case .hrvStatus: try await hrvStatus(variant)
        case .oxygenSaturation: try await vital(.oxygenSaturation, .current)
        case .respiratoryRate: try await vital(.respiratoryRate, .current)
        case .wristTemperature: try await wristTemperature(variant)
        case .steps: try await cumulative(.steps, goal: .steps, variant)
        case .activeEnergy: try await cumulative(.activeEnergy, goal: .activeEnergy, variant)
        case .exerciseMinutes: try await cumulative(.exerciseMinutes, variant)
        case .intensityMinutes: try await intensityMinutes()
        case .dayIntensity: try await dayIntensity()
        case .distance: try await cumulative(.distance, variant)
        case .floors: try await cumulative(.floors, goal: .floors, variant)
        case .standHours: totals(try await source.standHours(days: 8), decimals: 0, unit: String(localized: "h", bundle: .module, comment: "Unit: hours"), variant: variant)
        case .lastWorkout: try await lastWorkout()
        case .weeklyTraining: variant == .fourWeeks ? try await fourWeekTraining() : try await weeklyTraining()
        case .sports: try await sports(days: variant == .fourWeeks ? 28 : 7)
        case .strain: try await strain()
        case .recoveryTime: try await recoveryTime()
        case .vo2Max: try await vo2Max()
        case .heartRateRecovery: try await heartRateRecovery()
        case .weight: try await weight()
        case .bloodPressure: try await bloodPressure()
        case .mobility: try await mobility()
        case .last30Days: try await last30Days()
        }
    }

    // MARK: - Helpers

    /// Start of each of the last `count` days, oldest first, ending today.
    func lastDays(_ count: Int) -> [Date] {
        scores.lastDays(count)
    }

    /// False when building a past day's cards for the calendar, where "Today" would be wrong.
    var isToday: Bool { scores.isToday }
    var todayLabel: String { isToday ? String(localized: "Today", bundle: .module) : String(localized: "That day", bundle: .module) }
    var tonightLabel: String { isToday ? String(localized: "Tonight", bundle: .module) : String(localized: "That night", bundle: .module) }
    var lastNightLabel: String { isToday ? String(localized: "Last night", bundle: .module) : String(localized: "Night before", bundle: .module) }
    /// Resources at the end of a past day.
    var nowLabel: String { isToday ? String(localized: "Now", bundle: .module) : String(localized: "End of day", bundle: .module) }
    var yesterdayLabel: String { dayLabel(calendar.date(byAdding: .day, value: -1, to: now)!) }

    func dayLabel(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return todayLabel }
        if isToday, let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday", bundle: .module)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    func format(_ value: Double, _ decimals: Int, signed: Bool = false) -> String {
        value.formatted(.number.precision(.fractionLength(decimals))
            .sign(strategy: signed ? .always(includingZero: false) : .automatic))
    }

    /// "1,580 to go · goal 10,000", or "Goal reached" at or above it (#288).
    static func goalComparison(_ value: Double, goal: Double, decimals: Int) -> String {
        guard let remaining = GoalProgress.remaining(value, goal: goal, decimals: decimals) else {
            return String(localized: "Goal reached", bundle: .module)
        }
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(decimals))
        return String(localized: "\(remaining.formatted(style)) to go · goal \(goal.formatted(style))", bundle: .module,
                      comment: "What is left to reach today's goal, e.g. 1,580 to go · goal 10,000")
    }

    static func learningProgress(_ value: String, of goal: String) -> String {
        String(localized: "\(value) of \(goal) · Learning", bundle: .module, comment: "Measured progress toward a provisional goal")
    }

    /// "24:10" under an hour, "1:51:20" above.
    static func raceTime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, secs) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    static func signedMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let sign = minutes > 0 ? "+" : (minutes < 0 ? "−" : "±")
        return sign + DurationText.hoursMinutes(Double(abs(minutes)) * 60)
    }
}
