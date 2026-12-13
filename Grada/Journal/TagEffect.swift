import Foundation

/// How a journal tag changes the night after: the nights after days with the tag against nights after journaled
/// days without it, from the user's own data (#103). Days with no journal entry count on neither side (#239).
///
/// A difference counts only when a 95% interval for it leaves out zero: Welch's t-test, using Student's t for
/// Welch's degrees of freedom rather than 2, which is too lenient with 5 nights a side. With night-to-night HRV
/// varying 10–20%, a few nights can't separate a one-drink effect, and this keeps such noise from reading as an
/// effect.
nonisolated struct TagEffect: Equatable {
    enum Metric: CaseIterable {
        case hrv, sleepingHeartRate, sleep, rem, deep, awake

        var title: String {
            switch self {
            case .hrv: String(localized: "HRV")
            case .sleepingHeartRate: String(localized: "Sleeping HR")
            case .sleep: String(localized: "Sleep")
            case .rem: String(localized: "REM")
            case .deep: String(localized: "Deep sleep")
            case .awake: String(localized: "Awake", comment: "Sleep stage: time awake during the night")
            }
        }

        /// The unit `caption` shows a difference in: whole ms, whole bpm, whole minutes (`DurationText`) (#253).
        var resolution: Double {
            switch self {
            case .hrv, .sleepingHeartRate: 1
            case .sleep, .rem, .deep, .awake: 60
            }
        }

        /// A difference's size as `caption` shows it: rounded to `resolution`, the same rounding as `DurationText`.
        func shownSize(_ difference: Double) -> Double {
            (abs(difference) / resolution).rounded() * resolution
        }
    }

    enum Change: Equatable {
        /// Fewer than `minimumNights` nights on a side.
        case notEnough
        /// Within what the nights' own spread explains.
        case withinVariation
        /// Nights with the tag minus nights without, in the metric's units.
        case changed(Double)
    }

    struct Row: Equatable {
        let metric: Metric
        /// Nil with fewer than `minimumNights` nights.
        let with: Double?
        let without: Double?
        let nightsWith: Int
        let nightsWithout: Int
        let change: Change
    }

    /// The tags Grada compares and the outcomes the evidence links them to: alcohol lowers HRV and raises heart
    /// rate in a dose-dependent way (Pietilä et al. 2018, JMIR Ment Health 5:e23); caffeine's evidence is on sleep
    /// (Gardiner et al. 2023, Sleep Med Rev 69:101764), so only its sleep outcomes are shown.
    static let compared: [(tag: JournalTag, metrics: [Metric])] = [
        (.alcohol, [.hrv, .sleepingHeartRate, .sleep, .rem]),
        (.caffeine, [.sleep, .deep, .awake]),
    ]
    /// Nights after these days are left out of every comparison: they'd skew both sides.
    static let excluding: Set<JournalTag> = [.illness, .nightShift]
    /// Nights each side needs before a difference is shown; no study sets one, so 5 is Grada's estimate.
    static let minimumNights = 5
    /// Days looked back over: long enough to collect tagged nights, short enough to reflect current habits.
    static let windowDays = 90

    /// One metric's row from its values on the nights with and without the tag. A difference past the interval
    /// that `caption` would show as 0 (under half a ms, bpm or minute) is within variation too (#253).
    static func row(_ metric: Metric, with tagged: [Double], without untagged: [Double]) -> Row {
        let enough = tagged.count >= minimumNights && untagged.count >= minimumNights
        let with = enough ? Baseline.average(tagged) : nil
        let without = enough ? Baseline.average(untagged) : nil
        guard let with, let without, let halfWidth = welchHalfWidth(tagged, untagged) else {
            return Row(metric: metric, with: with, without: without, nightsWith: tagged.count, nightsWithout: untagged.count,
                       change: .notEnough)
        }
        let difference = with - without
        return Row(metric: metric, with: with, without: without, nightsWith: tagged.count, nightsWithout: untagged.count,
                   change: abs(difference) > halfWidth && metric.shownSize(difference) > 0 ? .changed(difference) : .withinVariation)
    }

    /// Half the width of the two-sided 95% interval for the difference between two samples' means: Welch's t-test,
    /// with Student's t for the Welch–Satterthwaite degrees of freedom. Nil with fewer than two values on a side.
    static func welchHalfWidth(_ first: [Double], _ second: [Double]) -> Double? {
        guard let firstSD = MonthSummary.standardDeviation(first), let secondSD = MonthSummary.standardDeviation(second)
        else { return nil }
        let firstVariance = firstSD * firstSD / Double(first.count)
        let secondVariance = secondSD * secondSD / Double(second.count)
        let standardError = (firstVariance + secondVariance).squareRoot()
        // Welch–Satterthwaite degrees of freedom; NaN when both samples are constant, where `criticalT` uses 1.96.
        let degrees = pow(firstVariance + secondVariance, 2)
            / (pow(firstVariance, 2) / Double(first.count - 1) + pow(secondVariance, 2) / Double(second.count - 1))
        return criticalT(degrees) * standardError
    }

    /// Student's t two-sided 95% critical values for 1 to 40 degrees of freedom (#252).
    private static let tTable: [Double] = [12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228,
                                           2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086,
                                           2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042,
                                           2.040, 2.037, 2.035, 2.032, 2.030, 2.028, 2.026, 2.024, 2.023, 2.021]

    /// The two-sided 95% critical value of Student's t. Fractional degrees round down, the stricter side; past 40
    /// the first Cornish–Fisher term on the normal 1.96 is at most 0.002 below Student's t up to 120 degrees, and
    /// closer beyond (#252). Non-finite degrees, or too many to count, use the normal 1.96.
    static func criticalT(_ degrees: Double) -> Double {
        guard degrees.isFinite, degrees < Double(Int.max) else { return 1.96 }
        let whole = Int(max(1, degrees))
        if whole <= tTable.count { return tTable[whole - 1] }
        let z = 1.959964
        return z + (z * z * z + z) / (4 * Double(whole))
    }

    /// Each compared tag's rows. `logged` holds each journaled day key's tags; `nights` holds each night's values
    /// by the day it ended. A tag on day D pairs with the night ending on D + 1. A day with no key wasn't journaled,
    /// so nothing is known about it and its night counts on neither side (#239).
    ///
    /// Days are stepped from noon and the night's key is the start of the next calendar day: where daylight saving
    /// starts at midnight, a day starts at 01:00, and a day stepped from midnight keeps 01:00 after it, missing the
    /// nights' `startOfDay` keys (#254).
    static func effects(logged: [String: Set<JournalTag>], nights: [Date: [Metric: Double]],
                        calendar: Calendar, now: Date = .now) -> [JournalTag: [Row]] {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now)!
        let pairs: [(tags: Set<JournalTag>, night: [Metric: Double])] = (1...windowDays).compactMap { offset in
            let dayNoon = calendar.date(byAdding: .day, value: -offset, to: noon)!
            let day = calendar.startOfDay(for: dayNoon)
            let nightKey = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: dayNoon)!)
            guard let tags = logged[DayKey.make(day, calendar: calendar)], excluding.isDisjoint(with: tags), let night = nights[nightKey]
            else { return nil }
            return (tags, night)
        }
        var result: [JournalTag: [Row]] = [:]
        for (tag, metrics) in compared {
            let with = pairs.filter { $0.tags.contains(tag) }, without = pairs.filter { !$0.tags.contains(tag) }
            result[tag] = metrics.map { metric in
                row(metric, with: with.compactMap { $0.night[metric] }, without: without.compactMap { $0.night[metric] })
            }
        }
        return result
    }

    /// One line for under the tag: the changes beyond the usual variation, or what's still missing.
    static func caption(_ rows: [Row]) -> String {
        guard rows.contains(where: { $0.change != .notEnough }) else {
            let logged = rows.map(\.nightsWith).max() ?? 0
            return logged < minimumNights ? String(localized: "Night after: \(logged) of \(minimumNights) days logged")
                : String(localized: "Night after: needs more nights to compare")
        }
        let changes = rows.compactMap { row -> String? in
            guard case .changed(let difference) = row.change else { return nil }
            let shown = row.metric.shownSize(difference)
            let size = switch row.metric {
            case .hrv: String(localized: "\(Int(shown)) ms")
            case .sleepingHeartRate: String(localized: "\(Int(shown)) bpm")
            case .sleep, .rem, .deep, .awake: DurationText.hoursMinutes(shown)
            }
            return "\(row.metric.title) \(difference > 0 ? "↑" : "↓") \(size)"
        }
        return changes.isEmpty ? String(localized: "Night after: no clear change")
            : String(localized: "Night after: \(changes.joined(separator: " · "))")
    }

    /// Each night's values over the window, by the day it ended. Stages only for nights that have them.
    static func nights(source: HealthDataSource) async throws -> [Date: [Metric: Double]] {
        var result: [Date: [Metric: Double]] = [:]
        for night in try await source.overnight(days: windowDays + 1) {
            result[night.wakeDay, default: [:]][.hrv] = night.hrv
            result[night.wakeDay, default: [:]][.sleepingHeartRate] = night.heartRate
        }
        for night in try await source.sleepNights(days: windowDays + 1) where night.asleep > 0 {
            result[night.wakeDay, default: [:]][.sleep] = night.asleep
            guard !night.stages.isEmpty else { continue }
            result[night.wakeDay, default: [:]][.rem] = night.stages[.rem] ?? 0
            result[night.wakeDay, default: [:]][.deep] = night.stages[.deep] ?? 0
            result[night.wakeDay, default: [:]][.awake] = night.stages[.awake] ?? 0
        }
        return result
    }
}
