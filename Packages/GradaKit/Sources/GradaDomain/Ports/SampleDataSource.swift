import Foundation

/// Made-up but realistic data for SwiftUI previews and the simulator, which has no Health data.
/// Enable in the app with the `-SampleData` launch argument.
public nonisolated struct SampleDataSource: HealthDataSource, Sendable {
    var calendar: Calendar = .current

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] {
        var random = SeededRandom(seed: UInt64(metric.hashSeed))
        let (base, spread): (Double, Double) = switch metric {
        case .restingHeartRate: (54, 2)
        case .hrv: (62, 7)
        case .oxygenSaturation: (97, 0.8)
        case .respiratoryRate: (14.5, 0.6)
        case .wristTemperature: (35.6, 0.15)
        case .steps: (9_000, 2_500)
        case .activeEnergy: (520, 120)
        case .exerciseMinutes: (38, 15)
        case .distance: (6.5, 2)
        case .floors: (9, 4)
        case .vo2Max: (47, 0.4)
        case .bodyMass: (74, 0.4)
        case .bodyFat: (18, 0.4)
        case .leanBodyMass: (60.5, 0.3)
        case .height: (178, 0)
        case .bloodPressureSystolic: (121, 5)
        case .bloodPressureDiastolic: (78, 4)
        case .walkingSpeed: (1.32, 0.05)
        case .walkingStepLength: (72, 2)
        case .walkingAsymmetry: (2.5, 1)
        case .walkingSteadiness: (91, 2)
        }
        // VO₂ max is only measured every few days, weight every other morning, blood pressure every third day,
        // body fat and Walking Steadiness weekly, height once a month.
        let every = switch metric {
        case .vo2Max: 5
        case .bloodPressureSystolic, .bloodPressureDiastolic: 3
        case .walkingSteadiness: 7
        case .bodyMass: 2
        case .bodyFat, .leanBodyMass: 7
        case .height: 30
        default: 1
        }
        return lastDays(days).enumerated().map { index, day in
            if (days - 1 - index) % every != 0 { return DayValue(day: day, value: nil) }
            var value = base + spread * random.nextSigned()
            // Today is still in progress for daily totals.
            if metric.isCumulative, index == days - 1 { value *= 0.7 }
            return DayValue(day: day, value: max(0, value))
        }
    }

    /// Overnight HRV runs a little above the daily average, sleeping heart rate a little below resting.
    /// Bed around 23:00 and up around 07:00, give or take 20 minutes.
    public func overnight(days: Int) async throws -> [OvernightVitals] {
        let hrv = try await daily(.hrv, days: days)
        let resting = try await daily(.restingHeartRate, days: days)
        var random = SeededRandom(seed: 13)
        return zip(hrv, resting).map { hrv, resting in
            OvernightVitals(
                wakeDay: hrv.day,
                hrv: hrv.value.map { $0 + 3 },
                heartRate: resting.value.map { $0 - 4 },
                bedtime: hrv.day.addingTimeInterval(-3600 + 1200 * random.nextSigned()),
                wakeTime: hrv.day.addingTimeInterval(7 * 3600 + 1200 * random.nextSigned())
            )
        }
    }

    public func standHours(days: Int) async throws -> [DayValue] {
        var random = SeededRandom(seed: 7)
        return lastDays(days).map { DayValue(day: $0, value: (10 + 3 * random.nextSigned()).rounded()) }
    }

    /// Drawn from last night back, so a night keeps its length however many days are asked for (#220).
    public func sleepNights(days: Int) async throws -> [SleepNight] {
        var random = SeededRandom(seed: 11)
        return lastDays(days).reversed().map { day in
            let total = (7.4 + 0.6 * random.nextSigned()) * 3600
            return SleepNight(
                wakeDay: day,
                stages: [.deep: total * 0.17, .rem: total * 0.23, .core: total * 0.6, .awake: 1_400],
                unspecified: 0
            )
        }.reversed()
    }

    public func workouts(days: Int) async throws -> [WorkoutSummary] {
        let pattern: [(String, String, Double)?] = [
            ("Run", "figure.run", 45), nil, ("Strength", "figure.strengthtraining.traditional", 50), nil,
            ("Ride", "figure.outdoor.cycle", 75), ("Run", "figure.run", 32), nil,
        ]
        // Strength days end with an evening walk, so some days hold two sports. The pattern counts back
        // from today, so a day keeps its workouts however many days are asked for.
        return lastDays(days).enumerated().reversed().flatMap { offset, day -> [WorkoutSummary] in
            let index = days - 1 - offset
            guard let (name, symbol, minutes) = pattern[index % pattern.count] else { return [] }
            let morning = WorkoutSummary(
                id: "sample-\(index)",
                start: calendar.date(byAdding: .hour, value: 7, to: day)!,
                duration: minutes * 60,
                storedName: name,
                symbol: symbol,
                energyKcal: minutes * 9,
                averageHeartRate: name == "Run" ? 152 : 138
            )
            guard name == "Strength" else { return [morning] }
            let walk = WorkoutSummary(
                id: "sample-\(index)-walk",
                start: calendar.date(byAdding: .hour, value: 18, to: day)!,
                duration: 30 * 60,
                storedName: "Walk",
                symbol: "figure.walk",
                energyKcal: 120,
                averageHeartRate: 98
            )
            return [walk, morning]
        }
    }

    /// Minute by minute: heart rate climbing through a warm-up with a surge every 10 minutes, steady
    /// distance for distance sports, and a loop route sized to the distance.
    public func workoutDetail(_ workout: WorkoutSummary) async throws -> WorkoutDetail {
        let profile: (heartRate: Double, metersPerSecond: Double?, climb: Double?) = switch workout.sampleType {
        case .running: (150, 2.9, 45)
        case .cycling: (138, 7.5, 160)
        case .walking: (102, 1.4, 12)
        default: (118, nil, nil)
        }
        var random = SeededRandom(seed: UInt64(workout.start.timeIntervalSince1970))
        var heartRate: [TimedValue] = []
        var track: [TimedValue] = []
        for minute in 0...Int(workout.duration / 60) {
            let date = workout.start.addingTimeInterval(Double(minute) * 60)
            let warmUp = min(Double(minute) / 8, 1)
            let surge = minute % 10 >= 7 ? 14.0 : 0
            heartRate.append(TimedValue(date: date, value: 85 + (profile.heartRate - 85 + surge) * warmUp + 3 * random.nextSigned()))
            if let speed = profile.metersPerSecond, minute > 0 {
                track.append(TimedValue(date: date, value: (track.last?.value ?? 0) + speed * 60 * (1 + 0.1 * random.nextSigned())))
            }
        }
        let distance = track.last?.value
        var route: [RoutePoint] = []
        if let distance {
            // A loop around a park whose length matches the distance; a degree of longitude is shorter here.
            let radius = distance / (2 * .pi) / 111_000
            route = (0...160).map { step in
                let angle = Double(step) / 160 * 2 * .pi
                return RoutePoint(latitude: 51.5073 + radius * sin(angle) * (1 + 0.08 * sin(angle * 4)),
                                  longitude: -0.1657 + radius * 1.6 * cos(angle))
            }
        }
        return WorkoutDetail(heartRate: heartRate, maxHeartRate: heartRate.map(\.value).max(), distance: distance,
                             distanceTrack: track, elevationGain: profile.climb, route: route,
                             effort: try await workoutEfforts(days: 400)[workout.id])
    }

    /// About 50 bpm asleep, 70 awake, and workout effort during the sample workouts: runs at threshold, the rest easy.
    public func heartRate(in interval: DateInterval) async throws -> [TimedValue] {
        let asleep = try await sleepPeriods(in: interval)
        let daysBack = calendar.days(from: interval.start, to: .now)
        let workouts = try await workouts(days: max(daysBack + 1, 1))
        var random = SeededRandom(seed: 3)
        var values: [TimedValue] = []
        var time = interval.start
        while time < min(interval.end, .now) {
            let base: Double
            if let workout = workouts.first(where: { time >= $0.start && time < $0.start.addingTimeInterval($0.duration) }) {
                base = workout.sampleType == .running ? 155 : 140
            } else if asleep.contains(where: { time >= $0.start && time < $0.end && $0.stage != .awake }) {
                base = 51
            } else if (12..<13).contains(calendar.component(.hour, from: time)) {
                // A lunchtime walk: light effort, below moderate, so Intensity Minutes don't change.
                base = 97
            } else {
                base = 72
            }
            values.append(TimedValue(date: time, value: base + 5 * random.nextSigned()))
            time.addTimeInterval(300)
        }
        return values
    }

    /// 23:00 to 07:00 every night, in 90-minute cycles of core, deep, REM and a short wake.
    public func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] {
        let cycle: [(SleepStage, TimeInterval)] = [(.core, 45 * 60), (.deep, 20 * 60), (.rem, 20 * 60), (.awake, 5 * 60)]
        var periods: [SleepPeriod] = []
        // Every night whose wake-up falls in the interval, so long windows (e.g. sleep regularity) have data too.
        let first = calendar.startOfDay(for: interval.start)
        let days = calendar.days(from: first, to: min(interval.end, .now)) + 1
        for day in (0..<max(days, 1)).map({ calendar.dayStart(byAdding: $0, to: first) }) {
            var time = calendar.date(byAdding: .hour, value: -1, to: day)!
            let wake = calendar.date(byAdding: .hour, value: 7, to: day)!
            var index = 0
            while time < wake {
                let (stage, length) = cycle[index % cycle.count]
                let end = min(time.addingTimeInterval(length), wake)
                if end <= .now, end > interval.start, time < interval.end {
                    periods.append(SleepPeriod(start: time, end: end, stage: stage))
                }
                time = end
                index += 1
            }
        }
        return periods
    }

    /// 40 minutes of daylight a day, and a 10-minute meditation every other day.
    public func time(in activity: TimedActivity, on day: Date) async throws -> TimeInterval? {
        switch activity {
        case .daylight: 40 * 60
        case .mindfulness: calendar.ordinality(of: .day, in: .era, for: day)!.isMultiple(of: 2) ? 10 * 60 : nil
        }
    }

    /// 20–27 bpm after each day's last workout.
    public func heartRateRecovery(days: Int) async throws -> [DayValue] {
        let workouts = try await workouts(days: days)
        let values = Dictionary(uniqueKeysWithValues: workouts.map { ($0.id, Double(20 + $0.id.utf8.reduce(0) { $0 + Int($1) } % 8)) })
        return HeartRateRecovery.byDay(values, workouts: workouts, days: lastDays(days), calendar: calendar)
    }

    /// Runs rated 6–7 by the user, rides 5 by Apple's estimate, the rest unrated.
    public func workoutEfforts(days: Int) async throws -> [String: WorkoutEffort] {
        Dictionary(uniqueKeysWithValues: try await workouts(days: days).compactMap { workout in
            switch workout.sampleType {
            case .running: (workout.id, WorkoutEffort(score: workout.duration > 40 * 60 ? 7 : 6, isEstimate: false))
            case .cycling: (workout.id, WorkoutEffort(score: 5, isEstimate: true))
            default: nil
            }
        })
    }

    /// Two cups of coffee a day, and two drinks on Saturdays.
    public func intake(_ intake: Intake, on day: Date) async throws -> Double? {
        switch intake {
        case .caffeine: 190
        case .alcoholicDrinks: calendar.component(.weekday, from: day) == 7 ? 2 : nil
        }
    }

    public func age() async throws -> Int? { 35 }
    public func biologicalSex() async throws -> BiologicalSex? { .male }

    public func highestHeartRate(days: Int) async throws -> Double? { 184 }

    /// Spreads the day's total over waking hours, busiest around lunch and early evening.
    public func hourly(_ metric: QuantityMetric, on day: Date) async throws -> [TimedValue] {
        let start = calendar.startOfDay(for: day)
        let daysAgo = calendar.days(from: start, to: .now)
        guard let total = try await daily(metric, days: daysAgo + 1).first?.value else { return [] }
        let weights: [Double] = [0, 0, 0, 0, 0, 0, 0.5, 1, 1.5, 1, 1, 1, 2, 1.5, 1, 1, 1, 1.5, 2, 1.5, 1, 0.5, 0.2, 0]
        let lastHour = calendar.isDateInToday(day) ? calendar.component(.hour, from: .now) : 23
        let share = weights[0...lastHour].reduce(0, +)
        return (0...lastHour).compactMap { hour in
            guard weights[hour] > 0 else { return nil }
            return TimedValue(date: calendar.date(byAdding: .hour, value: hour, to: start)!, value: total * weights[hour] / share)
        }
    }

    /// Half a year of history for the calendar.
    public func earliestDay() async throws -> Date? {
        lastDays(182).first
    }

    /// A watch records everything; the phone also counts steps, distance and floors. Oura last sent HRV a week ago.
    public func origins() async throws -> [DataKind: [DataOrigin]] {
        let today = calendar.startOfDay(for: .now)
        var origins = Dictionary(uniqueKeysWithValues: DataKind.allCases.map { ($0, [DataOrigin(name: "Apple Watch", lastDay: today)]) })
        for kind in [DataKind.steps, .distance, .floors] { origins[kind]!.append(DataOrigin(name: "iPhone", lastDay: today)) }
        origins[.hrv]!.append(DataOrigin(name: "Oura", lastDay: calendar.dayStart(byAdding: -7, to: today)))
        return origins
    }

    private func lastDays(_ count: Int) -> [Date] {
        calendar.dayStarts(count, endingOn: .now)
    }
}

/// Deterministic generator so previews look the same every time.
public nonisolated struct SeededRandom: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    /// A value in -1...1.
    public mutating func nextSigned() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53) * 2 - 1
    }
}

private nonisolated extension QuantityMetric {
    var hashSeed: Int { QuantityMetric.allCases.firstIndex(of: self)! + 1 }
}

private nonisolated extension WorkoutSummary {
    /// Sample workouts show the same names in every language, so they carry no `activityType`; their symbol tells it.
    var sampleType: WorkoutActivityType? { WorkoutNames.rawType(symbol: symbol).map(WorkoutNames.type(rawType:)) }
}
