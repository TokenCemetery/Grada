import Foundation

/// Weekly moderate and vigorous minutes against the WHO target, like Garmin Intensity Minutes.
public nonisolated enum IntensityMinutes {
    /// WHO: at least 150 minutes of moderate activity a week, or 75 vigorous. The guideline doesn't say "counts
    /// double"; that follows from the 150-to-75 ratio.
    static let weeklyTarget = 150.0
    /// ACSM bands as a share of heart rate reserve: moderate 40–59%, vigorous from 60%.
    private static let moderateReserve = 0.4
    private static let vigorousReserve = 0.6

    /// Moderate plus vigorous minutes, vigorous counted double, from 5-minute average heart rate.
    public static func total(heartRate: [TimedValue], restingHeartRate: Double, maxHeartRate: Double) -> Double {
        let reserve = maxHeartRate - restingHeartRate
        guard reserve > 0 else { return 0 }
        let minutesPerValue = Resources.step / 60
        return heartRate.reduce(0) { total, value in
            let share = (value.value - restingHeartRate) / reserve
            if share >= vigorousReserve { return total + 2 * minutesPerValue }
            if share >= moderateReserve { return total + minutesPerValue }
            return total
        }
    }

    /// Intensity minutes for each of the last `count` days, oldest first: from heart rate where the day has
    /// any, otherwise Apple's exercise minutes. Nil on days with neither. The resting heart rate is the average of the
    /// last `baselineDays` days.
    public static func byDay(_ count: Int, source: HealthDataSource, calendar: Calendar, now: Date,
                             baselineDays: Int = DailyScores.baselineNights) async throws -> [DayValue] {
        let days = calendar.dayStarts(count, endingOn: now)
        let heartRate = try await source.heartRate(in: DateInterval(start: days[0], end: max(now, days[count - 1])))
        let byDay = Dictionary(grouping: heartRate) { calendar.startOfDay(for: $0.date) }
        let exercise = try await source.daily(.exerciseMinutes, days: count)
        let restingHeartRate = Baseline.average(try await source.daily(.restingHeartRate, days: baselineDays).compactMap(\.value))
        let maxHeartRate = Resources.maxHeartRate(age: try await source.age(),
                                                  highestRecorded: try await source.highestHeartRate(days: 365))

        // A highest heart rate barely above resting (little history and no age) would count easy walking as
        // vigorous; the same guard as Day Intensity's, falling back to Apple's exercise minutes (#172).
        let usable = restingHeartRate.flatMap { resting in maxHeartRate.map { $0 > resting + 20 } } ?? false
        return days.indices.map { index in
            if usable, let values = byDay[days[index]], let restingHeartRate, let maxHeartRate {
                return DayValue(day: days[index], value: total(
                    heartRate: values, restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate))
            }
            return DayValue(day: days[index], value: exercise[index].value)
        }
    }
}

/// Waking time outside workouts split into the ACSM intensity bands by share of heart rate reserve
/// (Garber et al. 2011, Med Sci Sports Exerc 43:1334, Table 1). Workouts are left to Intensity Minutes.
public nonisolated enum DayIntensity {
    public enum Band: Int, CaseIterable, Sendable {
        /// Below 30% of heart rate reserve.
        case veryLight
        /// 30–39%.
        case light
        /// 40–59%.
        case moderate
        /// 60% and up: ACSM's vigorous (60–89%) and near-maximal (90%+) together.
        case vigorous
    }

    /// Lower bounds of light, moderate and vigorous as a share of heart rate reserve.
    static let lowerBounds = [0.3, 0.4, 0.6]

    static func band(_ heartRate: Double, restingHeartRate: Double, maxHeartRate: Double) -> Band {
        let share = (heartRate - restingHeartRate) / max(maxHeartRate - restingHeartRate, 1)
        return Band(rawValue: lowerBounds.filter { share >= $0 }.count)!
    }

    /// Seconds in each band from 5-minute average heart rates, skipping readings taken asleep and any that
    /// touch a workout, so workout time is never counted here as well as in Intensity Minutes. Empty when max heart
    /// rate isn't above resting (0 being a source's "no data"): there is no reserve to take a share of (#249).
    public static func time(heartRate: [TimedValue], sleep: [SleepPeriod], workouts: [DateInterval],
                     restingHeartRate: Double, maxHeartRate: Double) -> [Band: TimeInterval] {
        var seconds: [Band: TimeInterval] = [:]
        guard maxHeartRate > restingHeartRate else { return seconds }
        for reading in heartRate {
            let end = reading.date + Resources.step
            let middle = reading.date + Resources.step / 2
            let asleep = sleep.contains { $0.stage != .awake && $0.start <= middle && middle < $0.end }
            let inWorkout = workouts.contains { $0.start < end && reading.date < $0.end }
            guard !asleep, !inWorkout else { continue }
            seconds[band(reading.value, restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate), default: 0] += Resources.step
        }
        return seconds
    }
}

/// Seiler's three intensity zones by share of max heart rate: low below the first ventilatory threshold, threshold
/// between the two, high above the second. Seiler & Kjerland 2006 (Scand J Med Sci Sports
/// 16:49) built the three zones from those thresholds. Seiler 2010 (Int J Sports Physiol Perform 5:276, Table 1)
/// shows the Norwegian Olympic five-zone scale, whose zone 3, the band between the thresholds, is 82–87% of max
/// heart rate; Sylta et al. 2014 (Int J Sports Physiol Perform 9:100) collapsed that scale into three zones.
public nonisolated enum IntensityZones {
    public enum Zone: Int, CaseIterable, Sendable {
        case low, threshold, high
    }

    /// Lower bounds of threshold and high.
    public static let lowerBounds = [0.82, 0.88]

    /// Low for a max heart rate of 0 or below, a source's "no data" (#249).
    static func zone(_ heartRate: Double, maxHeartRate: Double) -> Zone {
        guard maxHeartRate > 0 else { return .low }
        return Zone(rawValue: lowerBounds.filter { heartRate / maxHeartRate >= $0 }.count)!
    }

    /// Seconds in low, threshold and high. Readings may come in any order (#248); each lasts until the next in
    /// time, up to `HeartRateZones.maxGap`, and the last one until `end`. All zeros for a max heart rate of 0 or
    /// below, a source's "no data" (#249).
    public static func time(_ heartRate: [TimedValue], end: Date, maxHeartRate: Double) -> [TimeInterval] {
        let heartRate = HeartRateZones.oldestFirst(heartRate)
        var seconds = Array(repeating: 0.0, count: Zone.allCases.count)
        guard maxHeartRate > 0 else { return seconds }
        for (index, reading) in heartRate.enumerated() {
            let next = index + 1 < heartRate.count ? heartRate[index + 1].date : end
            seconds[zone(reading.value, maxHeartRate: maxHeartRate).rawValue] +=
                min(max(next.timeIntervalSince(reading.date), 0), HeartRateZones.maxGap)
        }
        return seconds
    }
}
