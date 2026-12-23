import Foundation
import GradaDomain

nonisolated extension SnapshotBuilder {
    // MARK: - Vitals

    /// The vitals behind Health status; the calendar rates days with the same set.
    static let vitals: [(QuantityMetric, String)] = [
        (.hrv, String(localized: "HRV", bundle: .module)), (.restingHeartRate, String(localized: "RHR", bundle: .module, comment: "Abbreviation for resting heart rate")),
        (.respiratoryRate, String(localized: "Resp", bundle: .module, comment: "Abbreviation for respiratory rate")),
        (.oxygenSaturation, String(localized: "SpO₂", bundle: .module)), (.wristTemperature, String(localized: "Temp", bundle: .module, comment: "Abbreviation for temperature")),
    ]

    /// One value per day for a vital, oldest first. HRV is the night's, as Recovery and HRV status use: one series
    /// per night, from readings taken asleep, and the only HRV that Garmin and FIT files provide.
    static func vitalSeries(_ metric: QuantityMetric, days: Int, source: HealthDataSource) async throws -> [DayValue] {
        guard metric == .hrv else { return try await source.daily(metric, days: days) }
        return try await source.overnight(days: days).map { DayValue(day: $0.wakeDay, value: $0.hrv) }
    }

    /// Vitals from the night that ended today. Until it has (e.g. just after midnight),
    /// the previous night is shown instead, labelled "Yesterday".
    func healthStatus() async throws -> CardSnapshot {
        var allSeries: [(QuantityMetric, String, [DayValue])] = []
        for (metric, name) in Self.vitals {
            allSeries.append((metric, name, try await Self.vitalSeries(metric, days: baselineDays + 1, source: source)))
        }
        let todayIndex = baselineDays
        let hasToday = allSeries.contains { $0.2.last?.value != nil }
        let nightIndex = hasToday ? todayIndex : todayIndex - 1
        let period = hasToday ? lastNightLabel : yesterdayLabel

        var statuses: [VitalStatus] = []
        for (metric, name, series) in allSeries {
            let state: VitalStatus.State
            var rating: DayRating?
            if let value = series[nightIndex].value {
                let history = series[..<nightIndex].compactMap(\.value)
                if let range = Baseline.normalRange(history: history, minimumHalfWidth: metric.minimumHalfWidth) {
                    state = range.contains(value) ? .inRange : .outOfRange
                    rating = DayRatings.vital(value, normal: range)
                } else {
                    state = .calibrating
                }
            } else {
                state = .noData
            }
            statuses.append(VitalStatus(name: name, state: state, rating: rating, card: VitalStatus.card(for: metric)))
        }

        let measured = statuses.filter { $0.state != .noData }
        guard !measured.isEmpty else { return .noData(period: lastNightLabel) }
        let outOfRange = statuses.filter { $0.state == .outOfRange }.count
        let inRange = statuses.filter { $0.state == .inRange }.count

        var snapshot = CardSnapshot(period: period, value: nil, detail: .vitals(statuses))
        // The calendar's rule, so the color matches it and follows the color-blind palette (#203).
        let rating = DayRatings.healthStatus(outOfRange: outOfRange)
        if outOfRange > 0 {
            snapshot.value = outOfRange == 1 ? String(localized: "1 vital out of range", bundle: .module)
                : String(localized: "\(outOfRange) vitals out of range", bundle: .module)
            snapshot.tone = Self.tone(rating)
            snapshot.rating = rating
        } else if inRange == 0 {
            snapshot.value = String(localized: "Calibrating", bundle: .module)
            snapshot.comparison = String(localized: "Needs \(Baseline.minimumDays) nights of data", bundle: .module)
        } else {
            snapshot.value = String(localized: "All in range", bundle: .module)
            snapshot.tone = Self.tone(rating)
            snapshot.rating = rating
        }
        if snapshot.comparison == nil {
            // Only evaluated vitals count toward the total, so one still calibrating doesn't read as abnormal (#281).
            let normal = String(localized: "\(inRange) of \(inRange + outOfRange) vitals normal", bundle: .module)
            let calibrating = measured.count - inRange - outOfRange
            if calibrating == 0 {
                snapshot.comparison = normal
            } else {
                let learning = String(localized: "\(calibrating) calibrating", bundle: .module,
                                      comment: "Health Status: vitals measured but still learning their normal range")
                snapshot.comparison = String(localized: "\(normal) · \(learning)", bundle: .module)
            }
        }
        return snapshot
    }

    /// Discrete vitals: latest value from today or yesterday, compared with the personal normal range.
    /// Current marks it on the range; 7 days draws the line through the range.
    func vital(_ metric: QuantityMetric, _ variant: CardVariant) async throws -> CardSnapshot {
        let series = try await source.daily(metric, days: baselineDays + 1)
        guard let latestIndex = series.indices.suffix(2).last(where: { series[$0].value != nil }),
              let latest = series[latestIndex].value
        else { return .noData(period: todayLabel) }

        let history = series[..<latestIndex].compactMap(\.value)
        let range = Baseline.normalRange(history: history, minimumHalfWidth: metric.minimumHalfWidth)
        let comparison = range.map {
            String(localized: "Normal \(format($0.lowerBound, metric.decimals))–\(format($0.upperBound, metric.decimals))", bundle: .module)
        } ?? String(localized: "Calibrating", bundle: .module)
        // Low blood oxygen or HRV is the worry; for the others, a high reading is.
        let higherIsBetter = metric == .oxygenSaturation || metric == .hrv
        let isTodays = isToday && latestIndex == series.count - 1

        return CardSnapshot(
            period: dayLabel(series[latestIndex].day),
            value: format(latest, metric.decimals),
            unit: metric.unit,
            comparison: comparison,
            tone: range.map { $0.contains(latest) ? .neutral : .warning } ?? .neutral,
            rating: range.map { DayRatings.range(latest, normal: $0, higherIsBetter: higherIsBetter) },
            chart: variant == .week
                ? .line(series.suffix(7).map(\.value), normalRange: range)
                : range.map { .range(value: latest, normalRange: $0, higherIsBetter: higherIsBetter, decimals: metric.decimals) } ?? .none,
            recommendation: metric == .restingHeartRate && isTodays
                ? range.flatMap { Recommendations.restingHeartRate(latest, normal: $0) } : nil
        )
    }

    /// The 7 nights ending last night; until last night is recorded, the 7 ending yesterday.
    /// Current shows the 7-night average on a gauge: yellow above the baseline ("Unbalanced"), yellow then red
    /// below it ("Low" from twice the half-width under the mean). 7 days draws the line through the baseline.
    func hrvStatus(_ variant: CardVariant) async throws -> CardSnapshot {
        let period = String(localized: "Last \(HRVStatus.window) nights", bundle: .module)
        let chartDays = 7
        let nights = try await source.overnight(days: HRVStatus.baselineNights + HRVStatus.window + chartDays - 1).map(\.hrv)
        guard nights.suffix(HRVStatus.window + 1).contains(where: { $0 != nil }) else { return .noData(period: period) }

        let last = nights.count - 1
        let end = nights[last] == nil ? last - 1 : last
        guard let shown = HRVStatus.status(nights: nights, endingAt: end) else {
            return CardSnapshot(period: period, value: String(localized: "Calibrating", bundle: .module),
                                comparison: String(localized: "Needs \(HRVStatus.minimumBaselineNights + HRVStatus.window) nights of data", bundle: .module))
        }
        let baseline = "\(format(shown.baseline.lowerBound, 0))–\(format(shown.baseline.upperBound, 0))"
        let halfWidth = (shown.baseline.upperBound - shown.baseline.lowerBound) / 2
        return CardSnapshot(
            period: period,
            value: format(shown.average, 0),
            unit: QuantityMetric.hrv.unit,
            comparison: String(localized: "\(shown.state.word) · baseline \(baseline)", bundle: .module),
            tone: shown.state.tone,
            rating: shown.state.rating,
            chart: variant == .week
                ? .line((end - chartDays + 1...end).map { HRVStatus.status(nights: nights, endingAt: $0)?.average },
                        normalRange: shown.baseline)
                : .range(value: shown.average, normalRange: shown.baseline, below: halfWidth, above: .infinity),
            // Not from the night before when last night's HRV hasn't arrived, as for resting heart rate.
            recommendation: isToday && end == last ? Recommendations.hrv(shown.state) : nil
        )
    }

    /// Last night's wrist temperature against the personal normal range, colored by how far it rose.
    /// Current shows it on a gauge; 7 days draws the last 7 nights through the range.
    func wristTemperature(_ variant: CardVariant) async throws -> CardSnapshot {
        let series = try await source.daily(.wristTemperature, days: baselineDays + 1)
        guard let latestIndex = series.indices.suffix(2).last(where: { series[$0].value != nil }),
              let latest = series[latestIndex].value
        else { return .noData(period: lastNightLabel) }

        let toDisplay: (Double) -> Double = { Units.temperature($0, usesMetric: usesMetric) }
        let unit = Units.temperatureUnit(usesMetric: usesMetric)
        let history = series[..<latestIndex].compactMap(\.value)
        let period = latestIndex == series.count - 1 ? lastNightLabel : dayLabel(series[latestIndex].day)

        let week = series.suffix(7).map { $0.value.map(toDisplay) }
        guard history.count >= Baseline.minimumDays, let mean = Baseline.average(history) else {
            return CardSnapshot(period: period, value: format(toDisplay(latest), 1), unit: unit, comparison: String(localized: "Calibrating", bundle: .module),
                                chart: variant == .week ? .line(week, normalRange: nil) : .none)
        }
        let range = Baseline.normalRange(history: history, minimumHalfWidth: QuantityMetric.wristTemperature.minimumHalfWidth)
        let shownRange = range.map { toDisplay($0.lowerBound)...toDisplay($0.upperBound) }
        let deviation = (latest - mean) * (usesMetric ? 1 : 1.8)
        let chart: CardSnapshot.Chart = if variant == .week {
            .line(week, normalRange: shownRange)
        } else {
            // A rise can mean illness or a cycle phase; a cooler night is no concern.
            shownRange.map { .range(value: toDisplay(latest), normalRange: $0, higherIsBetter: false, decimals: 1) } ?? .none
        }
        return CardSnapshot(
            period: period,
            value: format(toDisplay(latest), 1),
            unit: unit,
            comparison: String(localized: "\(format(deviation, 1, signed: true))° vs baseline", bundle: .module),
            rating: range.map { DayRatings.range(latest, normal: $0, higherIsBetter: false) },
            chart: chart
        )
    }

    func vo2Max() async throws -> CardSnapshot {
        let series = try await source.daily(.vo2Max, days: 90)
        guard let latest = series.last(where: { $0.value != nil }), let value = latest.value else {
            return .noData(period: String(localized: "Latest", bundle: .module))
        }
        guard let age = try await source.age(), let sex = try await source.biologicalSex() else {
            // The last 7 days, gaps included: the chart labels its points as this week's weekdays.
            let points = series.suffix(7).map(\.value)
            return CardSnapshot(
                period: dayLabel(latest.day),
                value: format(value, 1),
                unit: QuantityMetric.vo2Max.unit,
                comparison: String(localized: "Add your age and sex in Apple Health", bundle: .module),
                chart: .line(Array(repeating: nil, count: 7 - points.count) + points, normalRange: nil)
            )
        }
        let bounds = VO2MaxZones.bounds(age: age, sex: sex)
        let zone = VO2MaxZones.zone(value, bounds: bounds)
        return CardSnapshot(
            period: dayLabel(latest.day),
            value: format(value, 1),
            unit: QuantityMetric.vo2Max.unit,
            comparison: zone.word,
            rating: zone.rating,
            chart: .zones(value: value, bounds: bounds)
        )
    }
}

nonisolated extension SnapshotBuilder {
    /// The average one-minute heart rate recovery of the last `HeartRateRecovery.cardWorkouts` workout days in the last
    /// `HeartRateRecovery.cardDays` days, marked when it's at or below Cole's cut-off (#131, #209).
    func heartRateRecovery() async throws -> CardSnapshot {
        let series = try await source.heartRateRecovery(days: HeartRateRecovery.cardDays)
        let recent = series.compactMap(\.value).suffix(HeartRateRecovery.cardWorkouts)
        guard let value = Baseline.average(Array(recent)) else {
            return .noData(period: String(localized: "Last 30 days", bundle: .module))
        }
        // The last 7 days, gaps included: the chart labels its points as this week's weekdays.
        let points = series.suffix(7).map(\.value)
        // The cut-off applies to the average, since one workout's finish can move it past 12 bpm.
        let slow = value <= HeartRateRecovery.slowCutOff
        return CardSnapshot(
            period: recent.count == 1 ? String(localized: "Last workout", bundle: .module)
                : String(localized: "Average of last \(recent.count) workouts", bundle: .module),
            value: format(value, 0),
            unit: QuantityMetric.restingHeartRate.unit,
            comparison: slow ? String(localized: "Slow: \(Int(HeartRateRecovery.slowCutOff)) bpm or less", bundle: .module)
                : String(localized: "Above \(Int(HeartRateRecovery.slowCutOff)) bpm", bundle: .module),
            tone: slow ? .warning : .neutral,
            rating: HeartRateRecovery.rating(value),
            chart: .line(Array(repeating: nil, count: 7 - points.count) + points, normalRange: nil)
        )
    }
}

nonisolated extension SnapshotBuilder {
    /// The latest weight in the last 30 days, with its BMI and WHO class when Apple Health has a height; otherwise
    /// the change since the first weighing in them. The chart shows the 30 days either way (#132).
    func weight() async throws -> CardSnapshot {
        let series = try await source.daily(.bodyMass, days: 30)
        guard let latest = series.last(where: { $0.value != nil }), let kilograms = latest.value else {
            return .noData(period: String(localized: "Latest", bundle: .module))
        }
        let unit = BodyMass.unit(usesMetric: usesMetric)
        let shown = { (kilograms: Double) in BodyMass.display(kilograms, usesMetric: usesMetric) }
        var comparison: String?
        if let height = try await source.latest(.height) {
            let bmi = BodyMass.bmi(kilograms: kilograms, centimeters: height)
            comparison = String(localized: "BMI \(format(bmi, 1)) · \(BodyMass.BMIClass(bmi).title)", bundle: .module,
                                comment: "Body mass index and its WHO class, e.g. BMI 23.4 · Normal")
        } else if let first = series.first(where: { $0.value != nil }), first.day < latest.day, let start = first.value {
            comparison = String(localized: "\(format(shown(kilograms) - shown(start), 1, signed: true)) \(unit) in 30 days", bundle: .module,
                                comment: "Weight change, e.g. −0.8 kg in 30 days")
        }
        return CardSnapshot(
            period: dayLabel(latest.day),
            value: format(shown(kilograms), 1),
            unit: unit,
            comparison: comparison,
            chart: .line(series.map { $0.value.map(shown) }, normalRange: nil)
        )
    }
}

nonisolated extension SnapshotBuilder {
    /// The latest day's cuff reading (the average when there were several) in the last 30 days, colored by its
    /// ACC/AHA category unless it's over `BloodPressure.freshDays` old, with the average of the 30 days' readings;
    /// the chart shows systolic (#135).
    func bloodPressure() async throws -> CardSnapshot {
        let systolic = try await source.daily(.bloodPressureSystolic, days: 30)
        let readings = BloodPressure.readings(systolic: systolic, diastolic: try await source.daily(.bloodPressureDiastolic, days: 30))
        guard let latest = readings.last else { return .noData(period: String(localized: "Latest", bundle: .module)) }
        let category = BloodPressure.Category(systolic: latest.systolic, diastolic: latest.diastolic)
        let average = BloodPressure.reading(systolic: readings.map(\.systolic).reduce(0, +) / Double(readings.count),
                                            diastolic: readings.map(\.diastolic).reduce(0, +) / Double(readings.count))
        let isFresh = calendar.days(from: latest.day, to: now) <= BloodPressure.freshDays
        return CardSnapshot(
            period: dayLabel(latest.day),
            value: BloodPressure.reading(systolic: latest.systolic, diastolic: latest.diastolic),
            unit: BloodPressure.unit,
            comparison: String(localized: "\(category.title) · 30-day avg \(average)", bundle: .module,
                               comment: "Blood pressure category and 30-day average, e.g. Normal · 30-day avg 118/76"),
            tone: isFresh ? Self.tone(category.rating) : .neutral,
            rating: isFresh ? category.rating : nil,
            chart: .line(systolic.map(\.value), normalRange: nil)
        )
    }
}

nonisolated extension SnapshotBuilder {
    /// The average walking speed of the last 7 days and Apple's Walking Steadiness class from them (#136). Speed is
    /// colored by Studenski's bands only from age 65, the ages they were found in. Without a speed in those 7 days,
    /// the latest in 30 shows plain, with its date.
    func mobility() async throws -> CardSnapshot {
        let speeds = try await source.daily(.walkingSpeed, days: 30)
        let recent = speeds.suffix(Mobility.recentDays).compactMap(\.value)
        let period: String, speed: Double
        var rating: DayRating?
        if let average = Baseline.average(recent) {
            period = String(localized: "Last 7 days", bundle: .module)
            speed = average
            rating = try await source.age().flatMap { $0 >= Mobility.studiedFromAge ? Mobility.rating(metersPerSecond: average) : nil }
        } else if let latest = speeds.last(where: { $0.value != nil }), let value = latest.value {
            period = dayLabel(latest.day)
            speed = value
        } else {
            return .noData(period: String(localized: "Latest", bundle: .module))
        }
        let steadiness = try await source.daily(.walkingSteadiness, days: Mobility.recentDays).last { $0.value != nil }?.value
            .flatMap(Mobility.Steadiness.init(percent:))
        return CardSnapshot(
            period: period,
            value: format(Mobility.speed(speed, usesMetric: usesMetric), 1),
            unit: Mobility.speedUnit(usesMetric: usesMetric),
            comparison: steadiness.map { String(localized: "Steadiness \($0.title) (Apple)", bundle: .module, comment: "Apple's Walking Steadiness class, e.g. Steadiness OK (Apple)") },
            tone: rating.map(Self.tone) ?? .neutral,
            rating: rating,
            chart: .line(speeds.map { $0.value.map { Mobility.speed($0, usesMetric: usesMetric) } }, normalRange: nil)
        )
    }
}

nonisolated extension QuantityMetric {
    public var unit: String {
        switch self {
        case .restingHeartRate: String(localized: "bpm", bundle: .module, comment: "Unit: beats per minute")
        case .hrv: String(localized: "ms", bundle: .module, comment: "Unit: milliseconds")
        case .oxygenSaturation: "%"
        case .respiratoryRate: String(localized: "br/min", bundle: .module, comment: "Unit: breaths per minute")
        case .wristTemperature: "°C"
        case .steps, .floors: ""
        case .activeEnergy: String(localized: "kcal", bundle: .module, comment: "Unit: kilocalories")
        case .exerciseMinutes: String(localized: "min", bundle: .module, comment: "Unit: minutes")
        case .distance: String(localized: "km", bundle: .module, comment: "Unit: kilometers")
        case .vo2Max: "ml/kg·min"
        case .bodyMass, .leanBodyMass: String(localized: "kg", bundle: .module, comment: "Unit: kilograms")
        case .bodyFat: "%"
        case .height: String(localized: "cm", bundle: .module, comment: "Unit: centimeters")
        case .bloodPressureSystolic, .bloodPressureDiastolic: BloodPressure.unit
        case .walkingSpeed: "m/s"
        case .walkingStepLength: String(localized: "cm", bundle: .module, comment: "Unit: centimeters")
        case .walkingAsymmetry, .walkingSteadiness: "%"
        }
    }

    var decimals: Int {
        switch self {
        case .respiratoryRate, .wristTemperature, .distance, .vo2Max, .bodyMass, .bodyFat, .leanBodyMass, .walkingAsymmetry: 1
        case .walkingSpeed: 2
        default: 0
        }
    }
}

nonisolated extension HRVStatus.State {
    /// Unbalanced warns like Low, unlike `SnapshotBuilder.tone(_:)` for a fair rating.
    var tone: CardSnapshot.Tone { self == .balanced ? .good : .warning }
}
