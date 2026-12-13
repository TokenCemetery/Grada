import Foundation
import Testing
@testable import Grada

// Edge cases for the training and activity calculators (#244). Each test states how the calculator should behave,
// from the cited study or guideline, from what the number means on the card, or from common sense about the
// measurement. Where the code doesn't do that yet, the expectation is wrapped in `withKnownIssue`.

/// A fixed-seed linear congruential generator (Knuth's MMIX constants), for repeatable property checks.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

private let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func reading(_ seconds: Double, _ value: Double) -> TimedValue {
    TimedValue(date: origin.addingTimeInterval(seconds), value: value)
}

/// Readings every 5 minutes from `origin`, as the 5-minute heart rate averages the day calculators take.
private func fiveMinute(_ heartRates: [Double]) -> [TimedValue] {
    heartRates.enumerated().map { reading(Double($0.offset) * 300, $0.element) }
}

struct HeartRateZonesEdgeTests {
    /// Edwards 1993: max 200, zones 1–5 start at 50, 60, 70, 80 and 90% of max, so at 100, 120, 140, 160 and
    /// 180 bpm. k / 200 rounds to the same double as each literal share, so the bound itself is exact.
    @Test(arguments: [(100.0, 1), (120, 2), (140, 3), (160, 4), (180, 5)])
    func boundStartsTheZoneAndOneBelowIsTheZoneUnder(heartRate: Double, zone: Int) {
        #expect(HeartRateZones.zone(heartRate, maxHeartRate: 200) == zone)
        let below: Int? = zone == 1 ? nil : zone - 1
        #expect(HeartRateZones.zone(heartRate - 1, maxHeartRate: 200) == below)
    }

    @Test func outsideTheZones() {
        #expect(HeartRateZones.zone(0, maxHeartRate: 200) == nil)
        #expect(HeartRateZones.zone(60, maxHeartRate: 200) == nil)
        #expect(HeartRateZones.zone(230, maxHeartRate: 200) == 5, "Above max is still the top zone")
    }

    @Test func emptyInputIsAllZeros() {
        #expect(HeartRateZones.time([], end: origin, maxHeartRate: 200) == [0, 0, 0, 0, 0])
    }

    @Test func oneReadingLastsUntilEnd() {
        #expect(HeartRateZones.time([reading(0, 150)], end: origin + 120, maxHeartRate: 200) == [0, 0, 120, 0, 0])
    }

    /// A 10-minute gap (watch off the wrist) counts at most `maxGap`, then the next reading's 60 seconds to `end`.
    @Test func gapCountsAtMostMaxGap() {
        let readings = [reading(0, 150), reading(600, 150)]
        #expect(HeartRateZones.time(readings, end: origin + 660, maxHeartRate: 200) == [0, 0, 60 + HeartRateZones.maxGap, 0, 0])
    }

    @Test func readingBelowZoneOneCountsNowhere() {
        let readings = [reading(0, 80), reading(60, 150)]
        #expect(HeartRateZones.time(readings, end: origin + 120, maxHeartRate: 200) == [0, 0, 60, 0, 0])
    }

    /// The last reading is 50 s after `end`: it adds nothing, and takes nothing away.
    @Test func lastReadingAfterEndCountsZero() {
        let readings = [reading(0, 150), reading(100, 185)]
        #expect(HeartRateZones.time(readings, end: origin + 50, maxHeartRate: 200) == [0, 0, 100, 0, 0])
    }

    /// The order records arrive in doesn't change the answer. Sorted: 185 bpm from 0 to 200 s (capped at 300) in
    /// zone 5, then 150 bpm from 200 to 300 s in zone 3.
    @Test func unsortedReadingsGiveTheSortedResult() {
        let sorted = [reading(0, 185), reading(200, 150)]
        #expect(HeartRateZones.time(sorted, end: origin + 300, maxHeartRate: 200) == [0, 0, 100, 0, 200])
        #expect(HeartRateZones.time(sorted.reversed(), end: origin + 300, maxHeartRate: 200) == [0, 0, 100, 0, 200])
    }

    /// Whatever the order and `end`: 5 entries, none negative, the same as the sorted readings.
    @Test func shuffledReadingsMatchSortedOnes() {
        var generator = SeededGenerator(state: 244)
        var mismatches = 0
        for _ in 0..<200 {
            let count = Int.random(in: 0...12, using: &generator)
            let readings = (0..<count).map { _ in
                reading(Double(Int.random(in: 0...3_600, using: &generator)), Double(Int.random(in: 40...220, using: &generator)))
            }
            let end = origin + Double(Int.random(in: 3_600...4_200, using: &generator))
            let seconds = HeartRateZones.time(readings, end: end, maxHeartRate: 200)
            #expect(seconds.count == 5)
            #expect(seconds.allSatisfy { $0 >= 0 }, "\(seconds)")
            let sorted = HeartRateZones.time(readings.sorted { $0.date < $1.date }, end: end, maxHeartRate: 200)
            if zip(seconds, sorted).contains(where: { abs($0 - $1) > 1e-6 }) { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }

    /// A max heart rate of 0 or below is missing data: no zone, no time in zones.
    @Test(arguments: [0.0, -1])
    func maxHeartRateMissing(max: Double) {
        #expect(HeartRateZones.zone(0, maxHeartRate: max) == nil)
        withKnownIssue("A max heart rate of 0 or below is missing data: no zone and no time in zones (#249)",
                       isIntermittent: true) {
            #expect(HeartRateZones.zone(150, maxHeartRate: max) == nil)
            #expect(HeartRateZones.time([reading(0, 150), reading(60, 0)], end: origin + 120, maxHeartRate: max)
                    == [0, 0, 0, 0, 0])
        }
    }
}

struct IntensityEdgeTests {
    // MARK: IntensityMinutes

    /// ACSM (Garber et al. 2011) and WHO: resting 60, max 160 is a reserve of 100, so moderate (40%) from 100 bpm
    /// and vigorous (60%) from 120. Each 5-minute reading counts 5 minutes, vigorous double.
    @Test(arguments: [(40.0, 0.0), (60, 0), (99, 0), (100, 5), (119, 5), (120, 10), (200, 10)])
    func intensityMinutesBands(heartRate: Double, minutes: Double) {
        #expect(IntensityMinutes.total(heartRate: fiveMinute([heartRate]), restingHeartRate: 60, maxHeartRate: 160) == minutes)
    }

    /// No reserve (max missing or not above resting) or no readings: nothing counts.
    @Test func intensityMinutesWithoutReserveOrReadings() {
        #expect(IntensityMinutes.total(heartRate: fiveMinute([150]), restingHeartRate: 170, maxHeartRate: 160) == 0)
        #expect(IntensityMinutes.total(heartRate: fiveMinute([150]), restingHeartRate: 60, maxHeartRate: 0) == 0)
        #expect(IntensityMinutes.total(heartRate: [], restingHeartRate: 60, maxHeartRate: 160) == 0)
    }

    // MARK: DayIntensity

    /// ACSM: resting 50, max 150 is a reserve of 100, so light from 80 bpm (30%), moderate from 90 (40%),
    /// vigorous from 110 (60%).
    @Test(arguments: [
        (30.0, DayIntensity.Band.veryLight), (50, .veryLight), (79, .veryLight), (80, .light), (89, .light),
        (90, .moderate), (109, .moderate), (110, .vigorous), (150, .vigorous), (190, .vigorous),
    ])
    func dayIntensityBands(heartRate: Double, band: DayIntensity.Band) {
        #expect(DayIntensity.band(heartRate, restingHeartRate: 50, maxHeartRate: 150) == band)
    }

    /// Resting at or above max: no crash, and a higher heart rate never reads as a lighter band.
    @Test(arguments: [(150.0, 150.0), (160, 150)])
    func dayIntensityWithoutReserve(resting: Double, max: Double) {
        let bands = stride(from: 0.0, through: 250, by: 1).map {
            DayIntensity.band($0, restingHeartRate: resting, maxHeartRate: max).rawValue
        }
        #expect(bands == bands.sorted())
    }

    /// A max heart rate of 0 is missing data, so an ordinary 70 bpm is not moderate or vigorous activity.
    @Test func dayIntensityWithMissingMaxCountsNoActivity() {
        let seconds = DayIntensity.time(heartRate: fiveMinute([70, 70]), sleep: [], workouts: [],
                                        restingHeartRate: 50, maxHeartRate: 0)
        withKnownIssue("A max heart rate of 0 is missing data; 70 bpm shouldn't count as moderate or vigorous (#249)") {
            #expect(seconds[.moderate, default: 0] == 0)
            #expect(seconds[.vigorous, default: 0] == 0)
        }
    }

    @Test func dayIntensityTimeOfNothingIsEmpty() {
        #expect(DayIntensity.time(heartRate: [], sleep: [], workouts: [], restingHeartRate: 50, maxHeartRate: 150).isEmpty)
    }

    /// The reading covers 0–300 s, its middle at 150 s. Asleep is any stage but awake, with or without stage detail.
    @Test func dayIntensitySkipsOnlyReadingsWhoseMiddleIsAsleep() {
        func seconds(_ sleep: [SleepPeriod]) -> [DayIntensity.Band: TimeInterval] {
            DayIntensity.time(heartRate: [reading(0, 95)], sleep: sleep, workouts: [], restingHeartRate: 50, maxHeartRate: 150)
        }
        func period(_ from: Double, _ to: Double, _ stage: SleepStage?) -> SleepPeriod {
            SleepPeriod(start: origin + from, end: origin + to, stage: stage)
        }
        #expect(seconds([period(140, 160, .core)]).isEmpty, "Middle asleep")
        #expect(seconds([period(150, 300, .deep)]).isEmpty, "Middle exactly at the sleep's start")
        #expect(seconds([period(140, 160, nil)]).isEmpty, "Asleep without stage detail")
        #expect(seconds([period(0, 150, .rem)]) == [.moderate: 300], "Sleep ends exactly at the middle")
        #expect(seconds([period(0, 140, .core)]) == [.moderate: 300], "Asleep for part, not the middle")
        #expect(seconds([period(0, 300, .awake)]) == [.moderate: 300], "Awake in bed is counted")
    }

    /// The reading covers 0–300 s; workout time belongs to Intensity Minutes, so only a reading that overlaps a
    /// workout is left out.
    @Test func dayIntensityWorkoutEdges() {
        func seconds(_ workout: DateInterval) -> [DayIntensity.Band: TimeInterval] {
            DayIntensity.time(heartRate: [reading(0, 120)], sleep: [], workouts: [workout], restingHeartRate: 50, maxHeartRate: 150)
        }
        #expect(seconds(DateInterval(start: origin + 300, duration: 600)) == [.vigorous: 300], "Ends as the workout starts")
        #expect(seconds(DateInterval(start: origin + 299, duration: 600)).isEmpty, "Overlaps it by a second")
        #expect(seconds(DateInterval(start: origin - 600, duration: 600)) == [.vigorous: 300], "Starts as the workout ends")
        #expect(seconds(DateInterval(start: origin - 600, duration: 601)).isEmpty, "Starts a second before it ends")
    }

    /// Each counted 5-minute reading adds 300 s.
    @Test func dayIntensityCountsFiveMinutesPerReading() {
        let seconds = DayIntensity.time(heartRate: fiveMinute([95, 95, 95]), sleep: [], workouts: [],
                                        restingHeartRate: 50, maxHeartRate: 150)
        #expect(seconds == [.moderate: 900])
    }

    /// Resources starts its raised-heart-rate drain where DayIntensity starts light, so the two cards agree on what
    /// raised heart rate is. Resting 50, max 150: 30% of reserve is 80 bpm.
    @Test func resourcesRaisedHeartRateStartsWhereLightStarts() throws {
        func cause(_ heartRate: Double) throws -> Resources.Cause {
            let steps = Resources.steps(interval: DateInterval(start: origin, duration: 0), heartRate: [reading(0, heartRate)],
                                        sleep: [], workouts: [], restingHeartRate: 50, maxHeartRate: 150)
            return try #require(steps.first).cause
        }
        #expect(DayIntensity.band(80, restingHeartRate: 50, maxHeartRate: 150) == .light)
        #expect(try cause(80) == .raisedHeartRate)
        #expect(DayIntensity.band(79.9, restingHeartRate: 50, maxHeartRate: 150) == .veryLight)
        #expect(try cause(79.9) != .raisedHeartRate)
    }

    // MARK: IntensityZones

    /// Seiler 2010: max 200, threshold from 82% (164 bpm), high from 88% (176).
    @Test(arguments: [(0.0, IntensityZones.Zone.low), (163, .low), (164, .threshold), (175, .threshold), (176, .high), (230, .high)])
    func intensityZoneBounds(heartRate: Double, zone: IntensityZones.Zone) {
        #expect(IntensityZones.zone(heartRate, maxHeartRate: 200) == zone)
    }

    @Test func intensityZoneTimeEdges() {
        #expect(IntensityZones.time([], end: origin, maxHeartRate: 200) == [0, 0, 0])
        #expect(IntensityZones.time([reading(0, 170)], end: origin + 90, maxHeartRate: 200) == [0, 90, 0])
        // A 20-minute gap counts `maxGap`.
        #expect(IntensityZones.time([reading(0, 180), reading(1_200, 120)], end: origin + 1_260, maxHeartRate: 200)
                == [60, 0, HeartRateZones.maxGap])
        // The last reading after `end` adds nothing.
        #expect(IntensityZones.time([reading(0, 120), reading(100, 180)], end: origin + 50, maxHeartRate: 200)
                == [100, 0, 0])
    }

    /// The order records arrive in doesn't change the answer (#248). Sorted: 185 bpm from 0 to 200 s in high (capped
    /// at 300), then 150 bpm from 200 to 300 s in low.
    @Test func unsortedReadingsGiveTheSortedIntensityZones() {
        let sorted = [reading(0, 185), reading(200, 150)]
        #expect(IntensityZones.time(sorted, end: origin + 300, maxHeartRate: 200) == [100, 0, 200])
        #expect(IntensityZones.time(sorted.reversed(), end: origin + 300, maxHeartRate: 200) == [100, 0, 200])
    }

    /// Sorted readings: three entries, adding up to each reading's time to the next (or `end`), capped at `maxGap`.
    @Test func intensityZonesSumToTheCappedDuration() {
        var generator = SeededGenerator(state: 82)
        for _ in 0..<200 {
            var time = 0.0
            let readings = (0..<Int.random(in: 1...15, using: &generator)).map { _ in
                defer { time += Double(Int.random(in: 0...900, using: &generator)) }
                return reading(time, Double(Int.random(in: 60...200, using: &generator)))
            }
            let end = readings.last!.date + Double(Int.random(in: 0...900, using: &generator))
            let next = readings.dropFirst().map(\.date) + [end]
            let expected = zip(readings, next).reduce(0.0) { $0 + min($1.1.timeIntervalSince($1.0.date), HeartRateZones.maxGap) }
            let seconds = IntensityZones.time(readings, end: end, maxHeartRate: 200)
            #expect(seconds.count == 3)
            #expect(abs(seconds.reduce(0, +) - expected) < 1e-6)
        }
    }

    /// A max heart rate of 0 or below is missing data: nothing counts as threshold or high.
    @Test(arguments: [0.0, -1])
    func intensityZonesWithMissingMax(max: Double) {
        let seconds = IntensityZones.time([reading(0, 150), reading(60, 70)], end: origin + 120, maxHeartRate: max)
        withKnownIssue("A max heart rate of 0 or below is missing data; nothing should count as threshold or high (#249)",
                       isIntermittent: true) {
            #expect(seconds[1] == 0)
            #expect(seconds[2] == 0)
        }
    }
}

struct StrainEdgeTests {
    // MARK: TrainingLoad, SessionRPE

    @Test func edwardsTRIMPOfNothingIsZero() {
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: []) == 0)
        #expect(TrainingLoad.edwardsTRIMP(timeInZones: [0, 0, 0, 0, 0]) == 0)
    }

    /// Edwards 1993: weights 1–5 per minute; the per-zone parts add up to the total, and more time in any zone
    /// never lowers it.
    @Test func edwardsTRIMPIsTheSumOfItsZones() {
        var generator = SeededGenerator(state: 1993)
        for _ in 0..<100 {
            let zones = (0..<5).map { _ in Double(Int.random(in: 0...3_600, using: &generator)) }
            let byZone = TrainingLoad.edwardsTRIMPByZone(timeInZones: zones)
            let total = TrainingLoad.edwardsTRIMP(timeInZones: zones)
            #expect(byZone.count == 5)
            #expect(abs(byZone.reduce(0, +) - total) < 1e-9)
            let expected = zones.enumerated().reduce(0.0) { $0 + Double($1.offset + 1) * $1.element / 60 }
            #expect(abs(total - expected) < 1e-9)
            var more = zones
            more[Int.random(in: 0..<5, using: &generator)] += 60
            #expect(TrainingLoad.edwardsTRIMP(timeInZones: more) > total)
        }
    }

    /// Foster 2001: CR-10 effort times minutes.
    @Test func sessionRPE() {
        #expect(SessionRPE.load(effort: 7, duration: 45 * 60) == 315)
        #expect(SessionRPE.load(effort: 7, duration: 0) == 0)
    }

    // MARK: Strain.ratio

    @Test func ratioOutsideTheArrayIsNil() {
        let loads: [Double?] = Array(repeating: 100, count: 28)
        #expect(Strain.ratio(loads: loads, endingAt: -1) == nil)
        #expect(Strain.ratio(loads: loads, endingAt: 28) == nil)
        #expect(Strain.ratio(loads: [], endingAt: 0) == nil)
    }

    /// Acute window is indices 21–27, chronic 0–27.
    @Test func ratioNeedsFourAcuteAndTwentyOneChronicDays() throws {
        // 4 acute (nil at 21–23) and 17 + 4 = 21 chronic (nil at 0–3).
        var exact: [Double?] = Array(repeating: 100, count: 28)
        for index in [0, 1, 2, 3, 21, 22, 23] { exact[index] = nil }
        #expect(try #require(Strain.ratio(loads: exact, endingAt: 27)) == Strain.Ratio(acute: 100, chronic: 100))
        // 3 acute (nil at 21–24), 24 chronic.
        var fewAcute: [Double?] = Array(repeating: 100, count: 28)
        for index in 21...24 { fewAcute[index] = nil }
        #expect(Strain.ratio(loads: fewAcute, endingAt: 27) == nil)
        // 7 acute, 13 + 7 = 20 chronic (nil at 0–7).
        var fewChronic: [Double?] = Array(repeating: 100, count: 28)
        for index in 0...7 { fewChronic[index] = nil }
        #expect(Strain.ratio(loads: fewChronic, endingAt: 27) == nil)
    }

    /// A day without heart rate is unknown, not a rest day: acute is the mean of four 300s, 300; chronic is
    /// (21 × 100 + 4 × 300) / 25 = 3300 / 25 = 132. Counting the nils as 0 would give 1200 / 7 and 3300 / 28.
    @Test func nilDaysNeverCountAsZeroLoad() throws {
        let loads: [Double?] = Array(repeating: 100, count: 21) + [300, nil, 300, nil, 300, nil, 300]
        let ratio = try #require(Strain.ratio(loads: loads, endingAt: 27))
        #expect(ratio.acute == 300)
        #expect(ratio.chronic == 132)
        #expect(ratio.value == 300.0 / 132)
    }

    /// No chronic load means no ratio, rather than an infinite or NaN one.
    @Test func zeroChronicLoadIsNil() {
        #expect(Strain.ratio(loads: Array(repeating: 0, count: 28), endingAt: 27) == nil)
    }

    /// Fewer than 28 days, but 21 of them with a load: 21 days of 100 is a ratio of 1.
    @Test func shortArrayWithEnoughDays() throws {
        let loads: [Double?] = Array(repeating: 100, count: 21)
        #expect(try #require(Strain.ratio(loads: loads, endingAt: 20)) == Strain.Ratio(acute: 100, chronic: 100))
        #expect(Strain.ratio(loads: loads, endingAt: 19) == nil, "Only 20 days up to index 19")
    }

    @Test func laterDaysDoNotCount() throws {
        let loads: [Double?] = Array(repeating: 100, count: 28) + Array(repeating: 1_000, count: 7)
        #expect(try #require(Strain.ratio(loads: loads, endingAt: 27)).value == 1)
    }

    // MARK: Strain.week

    /// Foster 1998 needs a full week: 7 days, all with a load, and some variation.
    @Test func weekNeedsSevenVariedDays() {
        let loads: [Double?] = [1, 2, 3, 4, 5, 6, 7]
        #expect(Strain.week(loads: loads, endingAt: 5) == nil)
        #expect(Strain.week(loads: loads, endingAt: 7) == nil)
        for missing in 0..<7 {
            var week = loads
            week[missing] = nil
            #expect(Strain.week(loads: week, endingAt: 6) == nil, "Day \(missing) without heart rate")
        }
        #expect(Strain.week(loads: Array(repeating: 50, count: 7), endingAt: 6) == nil)
    }

    /// Foster 1998, loads 1–7: total 28, mean 4, squared deviations 9 + 4 + 1 + 0 + 1 + 4 + 9 = 28, sample SD
    /// √(28/6), monotony 4 / √(28/6), strain 28 × monotony.
    @Test func weekOfOneToSeven() throws {
        let week = try #require(Strain.week(loads: [1, 2, 3, 4, 5, 6, 7], endingAt: 6))
        let monotony = 4 / (28.0 / 6).squareRoot()
        #expect(week.load == 28)
        #expect(abs(week.monotony - monotony) < 1e-12)
        #expect(abs(week.strain - 28 * monotony) < 1e-9)
        #expect(!week.isMonotonous)
    }

    /// Monotony above 2 is the warning. [6, 6, 6, 2, 2, 2, 4]: mean 4, squared deviations 6 × 4 = 24, SD √(24/6) = 2,
    /// monotony exactly 2. [6, 6, 5.9, 2, 2, 2.1, 4]: SD √(23.22/6) ≈ 1.967, monotony ≈ 2.03.
    @Test func monotonousOnlyAboveTwo() throws {
        let atTwo = try #require(Strain.week(loads: [6, 6, 6, 2, 2, 2, 4], endingAt: 6))
        #expect(atTwo.monotony == 2)
        #expect(!atTwo.isMonotonous)
        let above = try #require(Strain.week(loads: [6, 6, 5.9, 2, 2, 2.1, 4], endingAt: 6))
        #expect(above.monotony > 2.02 && above.monotony < 2.04)
        #expect(above.isMonotonous)
    }

    // MARK: word, rating

    /// Gabbett 2016: sweet spot 0.8–1.3, danger from 1.5.
    @Test(arguments: [
        (0.79, "Low", DayRating.fair), (0.8, "Optimal", .good), (1.3, "Optimal", .good),
        (1.31, "High", .fair), (1.49, "High", .fair), (1.5, "Very high", .poor), (Double.infinity, "Very high", .poor),
    ])
    func wordAndRatingThresholds(ratio: Double, word: String, rating: DayRating) {
        #expect(Strain.word(ratio) == word)
        #expect(Strain.rating(ratio) == rating)
    }

    /// The word and the color always tell the same story: "Optimal" is green, "Very high" red, "Low" and "High"
    /// yellow. Every hundredth from 0 to 3, and the doubles either side of each bound.
    @Test func wordAndRatingAlwaysAgree() {
        let bounds = [0.8, 1.3, 1.5].flatMap { [$0.nextDown, $0, $0.nextUp] }
        for ratio in (0...300).map({ Double($0) / 100 }) + bounds + [0, .greatestFiniteMagnitude] {
            let expected: [String: DayRating] = ["Low": .fair, "Optimal": .good, "High": .fair, "Very high": .poor]
            let word = Strain.word(ratio)
            #expect(expected[word] == Strain.rating(ratio), "\(ratio): \(word)")
        }
    }

    // MARK: LoadFocus

    @Test func sharesWithoutTimeAreNil() {
        #expect(LoadFocus.shares([]) == nil)
        #expect(LoadFocus.shares([0, 0, 0]) == nil)
    }

    @Test func sharesSumToOneAndNoneIsNegative() throws {
        var generator = SeededGenerator(state: 80)
        for _ in 0..<100 {
            let seconds = (0..<3).map { _ in Double(Int.random(in: 0...20_000, using: &generator)) }
            guard seconds.reduce(0, +) > 0 else { continue }
            let shares = try #require(LoadFocus.shares(seconds))
            #expect(shares.count == 3)
            #expect(abs(shares.reduce(0, +) - 1) < 1e-12)
            #expect(shares.allSatisfy { (0...1).contains($0) })
        }
    }

    /// A negative time in a zone is not a measurement; it must not produce a negative share or one above 100%.
    @Test func negativeTimeGivesNoNegativeShare() {
        let shares = LoadFocus.shares([-600, 1_200, 0])
        withKnownIssue("Shares should never be negative or above 1, even with a negative time in a zone (#249)") {
            #expect(shares.map { $0.allSatisfy { (0...1).contains($0) } } ?? true, "\(shares ?? [])")
        }
    }

    /// Seiler 2010: about 80% low. 2880 / 3600 = 0.8 rounds to the literal 0.8, on the target.
    @Test func lowShareRatingAtTheTarget() throws {
        #expect(LoadFocus.rating(lowShare: 0.8) == .good)
        #expect(LoadFocus.rating(lowShare: 0.8.nextDown) == .fair)
        let shares = try #require(LoadFocus.shares([2_880, 720]))
        #expect(shares == [0.8, 0.2])
        #expect(LoadFocus.rating(lowShare: shares[0]) == .good)
    }
}

struct RecoveryTimeEdgeTests {
    private let now = origin

    private func workout(endedHoursAgo hours: Double = 2, minutes: Double = 60, heartRate: Double? = nil,
                         zoneSeconds: [TimeInterval]? = nil) -> RecoveryTime.Workout {
        RecoveryTime.Workout(end: now.addingTimeInterval(-hours * 3600), duration: minutes * 60,
                             averageHeartRate: heartRate, zoneSeconds: zoneSeconds)
    }

    private func hoursFromNow(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    // MARK: zone

    /// 10 minutes in a zone sets the intensity; threshold counts time in high too.
    @Test(arguments: [
        ([0, 0, 599.0], IntensityZones.Zone.low), ([0, 0, 600], .high), ([0, 300, 300], .threshold),
        ([0, 540, 0], .low), ([0, 599, 0], .low), ([0, 600, 0], .threshold), ([3_600, 0, 0], .low),
    ])
    func zoneFromTimeInZones(seconds: [TimeInterval], zone: IntensityZones.Zone) {
        #expect(RecoveryTime.zone(workout(heartRate: 190, zoneSeconds: seconds), maxHeartRate: 200) == zone)
    }

    /// Max 200: without a timeline the average's Seiler zone decides; without either it is low.
    @Test func zoneWithoutTimeline() {
        #expect(RecoveryTime.zone(workout(heartRate: 163), maxHeartRate: 200) == .low)
        #expect(RecoveryTime.zone(workout(heartRate: 164), maxHeartRate: 200) == .threshold)
        #expect(RecoveryTime.zone(workout(heartRate: 176), maxHeartRate: 200) == .high)
        #expect(RecoveryTime.zone(workout(heartRate: nil), maxHeartRate: 200) == .low)
    }

    // MARK: hours

    /// ACSM (Garber et al. 2011): below 64% of max (128 bpm at max 200) is light activity, no recovery. Stanley
    /// et al. 2013: up to 24 h after low intensity.
    @Test(arguments: [(127.0, 60.0, 0.0), (128, 60, 24), (128, 180, 24), (128, 0, 0), (128, -30, 0)])
    func lowWorkoutHours(heartRate: Double, minutes: Double, hours: Double) {
        #expect(RecoveryTime.hours(workout(minutes: minutes, heartRate: heartRate), maxHeartRate: 200) == hours)
    }

    /// Stanley et al. 2013: 24–48 h after threshold, at least 48 h after high, whatever the duration.
    @Test(arguments: [1.0, 45, 300])
    func thresholdAndHighFollowStanley(minutes: Double) {
        let threshold = RecoveryTime.hours(workout(minutes: minutes, heartRate: 170), maxHeartRate: 200)
        #expect((24...48).contains(threshold))
        #expect(RecoveryTime.hours(workout(minutes: minutes, heartRate: 180), maxHeartRate: 200) == 48)
        let tempo = RecoveryTime.hours(workout(minutes: minutes, heartRate: 120, zoneSeconds: [0, 600, 0]), maxHeartRate: 200)
        #expect((24...48).contains(tempo), "10 minutes at threshold with a light average")
    }

    /// One workout: never negative, never above 48 h; a walk under 64% of max gives none.
    @Test func hoursStayWithinStanleysWindows() {
        var generator = SeededGenerator(state: 2013)
        for _ in 0..<500 {
            let minutes = Double(Int.random(in: -10...300, using: &generator))
            let heartRate: Double? = Bool.random(using: &generator) ? Double(Int.random(in: 60...210, using: &generator)) : nil
            let zones: [TimeInterval]? = Bool.random(using: &generator)
                ? (0..<3).map { _ in Double(Int.random(in: 0...3_600, using: &generator)) } : nil
            let hours = RecoveryTime.hours(workout(minutes: minutes, heartRate: heartRate, zoneSeconds: zones), maxHeartRate: 200)
            #expect((0...48).contains(hours), "\(minutes) min, \(heartRate ?? -1) bpm, \(zones ?? [])")
            if let heartRate, heartRate < 128, (zones.map { $0[1] + $0[2] < 600 } ?? true) {
                #expect(hours == 0, "A walk at \(heartRate) bpm")
            }
        }
    }

    /// More time at a higher intensity never gives fewer hours, and a longer low workout never gives fewer than a
    /// shorter one.
    @Test func moreOrHarderNeverRecoversFaster() {
        var generator = SeededGenerator(state: 48)
        for _ in 0..<500 {
            let minutes = Double(Int.random(in: 0...180, using: &generator))
            let heartRate: Double? = Bool.random(using: &generator) ? Double(Int.random(in: 60...200, using: &generator)) : nil
            let zones = (0..<3).map { _ in Double(Int.random(in: 0...900, using: &generator)) }
            let hours = RecoveryTime.hours(workout(minutes: minutes, heartRate: heartRate, zoneSeconds: zones), maxHeartRate: 200)
            let shift = Double(Int.random(in: 0...600, using: &generator))
            for harder in [[zones[0], zones[1] + shift, zones[2]], [zones[0], zones[1], zones[2] + shift],
                           [max(zones[0] - shift, 0), zones[1] + min(shift, zones[0]), zones[2]],
                           [zones[0], max(zones[1] - shift, 0), zones[2] + min(shift, zones[1])]] {
                let more = RecoveryTime.hours(workout(minutes: minutes, heartRate: heartRate, zoneSeconds: harder), maxHeartRate: 200)
                #expect(more >= hours, "\(zones) → \(harder)")
            }
            let longer = RecoveryTime.hours(workout(minutes: minutes + shift / 60, heartRate: heartRate, zoneSeconds: zones),
                                            maxHeartRate: 200)
            #expect(longer >= hours)
        }
    }

    /// A max heart rate of 0 or below is missing data, so it can't make a workout hard.
    @Test(arguments: [0.0, -1])
    func missingMaxGivesNoRecovery(max: Double) {
        let ride = workout(endedHoursAgo: 1, minutes: 60, heartRate: 150)
        withKnownIssue("A max heart rate of 0 or below is missing data; it shouldn't give recovery time (#249)",
                       isIntermittent: true) {
            #expect(RecoveryTime.hours(ride, maxHeartRate: max) == 0)
            #expect(RecoveryTime.recoveredAt(workouts: [ride], maxHeartRate: max, now: now, wake: nil, morningRecovery: nil) == nil)
        }
    }

    // MARK: recoveredAt

    private func recoveredAt(_ workouts: [RecoveryTime.Workout], wake: Date? = nil, morning: DayRating? = nil) -> Date? {
        RecoveryTime.recoveredAt(workouts: workouts, maxHeartRate: 200, now: now, wake: wake, morningRecovery: morning)
    }

    @Test func noWorkoutsIsNil() {
        #expect(recoveredAt([]) == nil)
    }

    /// A workout that hasn't finished by `now` isn't counted yet; one ending exactly now is.
    @Test func workoutEndingAfterNowIsIgnored() {
        #expect(recoveredAt([workout(endedHoursAgo: -1.0 / 3600, heartRate: 180)]) == nil)
        #expect(recoveredAt([workout(endedHoursAgo: 0, heartRate: 180)]) == hoursFromNow(48))
    }

    /// 60 minutes low ending 24 h ago: recovered exactly now, so no longer recovering.
    @Test func recoveryEndingExactlyNowIsNil() {
        #expect(recoveredAt([workout(endedHoursAgo: 24, heartRate: 140)]) == nil)
        #expect(recoveredAt([workout(endedHoursAgo: 24 - 1.0 / 3600, heartRate: 140)]) == hoursFromNow(1.0 / 3600))
    }

    /// A hard workout 20 h ago (48 h, so 28 h from now) outlasts an easy hour today (24 h, so 23 h from now),
    /// whichever order they come in.
    @Test func latestEndingRecoveryWins() {
        let hard = workout(endedHoursAgo: 20, heartRate: 180), easy = workout(endedHoursAgo: 1, heartRate: 140)
        #expect(recoveredAt([hard, easy]) == hoursFromNow(28))
        #expect(recoveredAt([easy, hard]) == hoursFromNow(28))
    }

    @Test func zeroHourWorkoutsNeverGiveADate() {
        let light = workout(endedHoursAgo: 1, heartRate: 100)
        let instant = workout(endedHoursAgo: 1, minutes: 0)
        #expect(recoveredAt([light, instant]) == nil)
        #expect(recoveredAt([light, instant], wake: now.addingTimeInterval(-3 * 3600), morning: .poor) == nil)
    }

    // MARK: Morning rule

    /// High (48 h) ending 40 h ago: runs to 8 h from now. Woke 3 h ago, so the next morning check is 21 h away.
    private var hard: RecoveryTime.Workout { workout(endedHoursAgo: 40, heartRate: 180) }
    private var wake: Date { now.addingTimeInterval(-3 * 3600) }

    /// The morning's HRV and resting heart rate say the body hasn't recovered: wait for the next morning's check.
    @Test(arguments: [DayRating.fair, .poor])
    func recoveryOffAtWakeRunsToTheNextMorning(morning: DayRating) {
        #expect(recoveredAt([hard], wake: wake, morning: morning) == hoursFromNow(21))
        // A high workout 4 h ago runs to 44 h from now, already past the next morning: unchanged.
        #expect(recoveredAt([workout(endedHoursAgo: 4, heartRate: 180)], wake: wake, morning: morning) == hoursFromNow(44))
        #expect(recoveredAt([hard], wake: now, morning: morning) == hoursFromNow(24), "Woke just now")
    }

    @Test func morningRuleNeedsAnOffRecoveryAndAPastWake() {
        #expect(recoveredAt([hard], wake: wake, morning: .good) == hoursFromNow(8))
        #expect(recoveredAt([hard], wake: wake, morning: nil) == hoursFromNow(8))
        #expect(recoveredAt([hard], wake: nil, morning: .poor) == hoursFromNow(8))
        #expect(recoveredAt([hard], wake: now.addingTimeInterval(3600), morning: .poor) == hoursFromNow(8), "Wake after now")
    }

    /// Recovery that had run out by the time of waking isn't revived by a poor morning.
    @Test func recoveryThatEndedBeforeWakeIsNotExtended() {
        // 60 minutes low ending 30 h ago: recovered 6 h ago, before waking 3 h ago.
        #expect(recoveredAt([workout(endedHoursAgo: 30, heartRate: 140)], wake: wake, morning: .poor) == nil)
        // Recovered exactly at wake: not still running.
        #expect(recoveredAt([workout(endedHoursAgo: 27, heartRate: 140)], wake: wake, morning: .poor) == nil)
    }
}

struct TrainingReadinessEdgeTests {
    private typealias Input = TrainingReadiness.Input

    /// Every input present and at its healthy limit.
    private var atLimits: Input {
        Input(sleepScore: .fair, recovering: false, hrvStatus: .balanced, loadRatio: Strain.sweetSpot.upperBound,
              recentSleep: 8 * 3600, recentNeed: 8 * 3600)
    }

    @Test func needsThreeInputs() throws {
        #expect(TrainingReadiness.status(Input(sleepScore: .good, recovering: false)) == nil)
        #expect(TrainingReadiness.status(Input(hrvStatus: .low, recentSleep: 0)) == nil)
        let three = try #require(TrainingReadiness.status(Input(sleepScore: .good, recovering: false, hrvStatus: .balanced)))
        #expect(three.measured == 3)
        let lastThree = try #require(TrainingReadiness.status(Input(hrvStatus: .balanced, loadRatio: 1, recentSleep: 8 * 3600)))
        #expect(lastThree.measured == 3)
    }

    /// Each input at the edge of its card's healthy range is not off: a yellow sleep score, a ratio of exactly
    /// 1.3 (Gabbett's sweet spot is inclusive), sleep exactly equal to the need.
    @Test func inputAtItsHealthyLimitIsNotOff() throws {
        let result = try #require(TrainingReadiness.status(atLimits))
        #expect(result == TrainingReadiness.Result(rating: .good, measured: 5, inRange: 5, reason: "Ready for hard training"))
        #expect(try #require(TrainingReadiness.status(Input(sleepScore: .good, recovering: false, loadRatio: 0.5))).rating == .good,
                "A low load leaves you fresh for hard training")
    }

    /// One step past each limit is off.
    @Test func justPastEachLimitIsOff() throws {
        var inputs: [(Input, String)] = []
        var input = atLimits
        input.sleepScore = .poor
        inputs.append((input, "Poor sleep"))
        input = atLimits
        input.recovering = true
        inputs.append((input, "Still recovering"))
        input = atLimits
        input.hrvStatus = .unbalanced
        inputs.append((input, "HRV unbalanced"))
        input = atLimits
        input.hrvStatus = .low
        inputs.append((input, "HRV low"))
        input = atLimits
        input.loadRatio = Strain.sweetSpot.upperBound.nextUp
        inputs.append((input, "Load rising fast"))
        input = atLimits
        input.recentSleep = 8 * 3600 - 1
        inputs.append((input, "Short sleep 3 nights"))
        for (input, reason) in inputs {
            let result = try #require(TrainingReadiness.status(input))
            #expect(result == TrainingReadiness.Result(rating: .fair, measured: 5, inRange: 4, reason: reason))
            #expect(result.word == "Moderate")
        }
    }

    /// Several off: the first in the order sleep, recovery, HRV, load, short sleep, and how many more.
    @Test func reasonNamesTheFirstOff() throws {
        let all = Input(sleepScore: .poor, recovering: true, hrvStatus: .low, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(all)).reason == "Poor sleep · 4 more off")
        let noSleep = Input(sleepScore: .good, recovering: true, hrvStatus: .low, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(noSleep)).reason == "Still recovering · 3 more off")
        let fromHRV = Input(recovering: false, hrvStatus: .unbalanced, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(fromHRV)).reason == "HRV unbalanced · 2 more off")
        let fromLoad = Input(sleepScore: .fair, hrvStatus: .balanced, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(fromLoad)).reason == "Load rising fast · 1 more off")
    }

    /// Every combination of inputs: nil below 3, else the rating follows the count off (0 good, 1 fair, 2 or more
    /// poor), the word matches the rating, and in range plus off is what was measured.
    @Test func ratingWordAndCountsAgreeForEveryCombination() throws {
        let need = SleepNeed.baseline
        for sleep in [nil, DayRating.good, .fair, .poor] {
            for recovering in [nil, false, true] {
                for hrv in [nil, HRVStatus.State.balanced, .unbalanced, .low] {
                    for ratio in [nil, 0.5, 1.3, 1.31] {
                        for recent in [nil, need, need - 1] {
                            let input = Input(sleepScore: sleep, recovering: recovering, hrvStatus: hrv, loadRatio: ratio,
                                              recentSleep: recent)
                            let present = [sleep != nil, recovering != nil, hrv != nil, ratio != nil, recent != nil].filter { $0 }.count
                            let off = [sleep == .poor, recovering == true, hrv.map { $0 != .balanced } ?? false,
                                       ratio.map { $0 > 1.3 } ?? false, recent.map { $0 < need } ?? false].filter { $0 }.count
                            guard present >= 3 else {
                                #expect(TrainingReadiness.status(input) == nil)
                                continue
                            }
                            let result = try #require(TrainingReadiness.status(input))
                            let rating: DayRating = off == 0 ? .good : off == 1 ? .fair : .poor
                            #expect(result.rating == rating)
                            #expect(result.measured == present)
                            #expect(result.inRange == present - off)
                            #expect(result.word == ["good": "High", "fair": "Moderate", "poor": "Low"][result.rating.rawValue])
                        }
                    }
                }
            }
        }
    }
}

struct SplitsEdgeTests {
    /// A point every 30 s, 100 m apart, up to `meters`: 5 min/km.
    private func steady(meters: Double) -> [TimedValue] {
        (1...Int(meters / 100)).map { reading(Double($0) * 30, Double($0) * 100) }
    }

    @Test func noDistanceNoSplits() {
        #expect(Splits.make(track: [], heartRate: [], start: origin).isEmpty)
        #expect(Splits.make(track: [reading(60, 0), reading(120, 0)], heartRate: [], start: origin).isEmpty)
    }

    /// 2.5 km at 5 min/km: 1000, 1000 and 500 m in 300, 300 and 150 s.
    @Test func steadyTwoAndAHalfKilometers() {
        let splits = Splits.make(track: steady(meters: 2_500), heartRate: [], start: origin)
        #expect(splits.map(\.meters) == [1_000, 1_000, 500])
        #expect(splits.map(\.duration) == [300, 300, 150])
    }

    /// One reading 3000 m in 900 s: three kilometers, interpolated at 300 s each.
    @Test func oneReadingAcrossSeveralMarks() {
        let splits = Splits.make(track: [reading(900, 3_000)], heartRate: [], start: origin)
        #expect(splits.map(\.meters) == [1_000, 1_000, 1_000])
        #expect(splits.allSatisfy { abs($0.duration - 300) < 1e-6 }, "\(splits.map(\.duration))")
    }

    /// A last stretch under 10% of a split is dropped; 10% is kept.
    @Test func lastStretchOfTenPercentIsKept() {
        let dropped = Splits.make(track: [reading(300, 1_000), reading(330, 1_099)], heartRate: [], start: origin)
        #expect(dropped.map(\.meters) == [1_000])
        let kept = Splits.make(track: [reading(300, 1_000), reading(330, 1_100)], heartRate: [], start: origin)
        #expect(kept.map(\.meters) == [1_000, 100])
        #expect(kept.map(\.duration) == [300, 30])
    }

    /// A GPS glitch that falls back is skipped: the kilometer is interpolated from 500 m at 100 s to 1500 m at
    /// 300 s, so it ends at 200 s, and the last 500 m take 100 s.
    @Test func distanceFallingBackIsSkipped() {
        let track = [reading(100, 500), reading(150, 400), reading(300, 1_500)]
        let splits = Splits.make(track: track, heartRate: [], start: origin)
        #expect(splits.map(\.meters) == [1_000, 500])
        #expect(splits.map(\.duration) == [200, 100])
    }

    /// Standing at 900 m until 280 s, then 1100 m at 300 s: the kilometer is crossed between the readings either
    /// side of it, at 290 s, not while standing still.
    @Test func standingStillIsNotSpreadOverTheSplit() {
        let track = [reading(100, 900), reading(280, 900), reading(300, 1_100)]
        let splits = Splits.make(track: track, heartRate: [], start: origin)
        #expect(splits.map(\.meters) == [1_000, 100])
        #expect(splits.map(\.duration) == [290, 10])
    }

    /// A length of 0 or below has no whole lengths to cross, so there are no splits rather than an endless loop (#250).
    @Test(arguments: [0.0, -500])
    func nonPositiveLengthHasNoSplits(length: Double) {
        #expect(Splits.make(track: steady(meters: 1_200), heartRate: [], start: origin, length: length).isEmpty)
    }

    /// Splits end at 300, 600 and 900 s. A reading exactly at a split's start is in it, one exactly at its end is
    /// in the next, and a split without readings has no average.
    @Test func heartRateBelongsToTheSplitItStarts() {
        let heartRate = [reading(0, 100), reading(200, 120), reading(300, 160), reading(450, 170), reading(900, 190)]
        let splits = Splits.make(track: steady(meters: 3_000), heartRate: heartRate, start: origin)
        #expect(splits.map(\.averageHeartRate) == [110, 165, nil])
    }

    /// 500 m splits: 500, 500 and 200 m in 150, 150 and 60 s; the 200 m is over 10% of 500.
    @Test func customLength() {
        let splits = Splits.make(track: steady(meters: 1_200), heartRate: [], start: origin, length: 500)
        #expect(splits.map(\.meters) == [500, 500, 200])
        #expect(splits.map(\.duration) == [150, 150, 60])
    }

    /// A track that keeps moving: distances add up to the distance covered (less a tail under 10% of a split),
    /// durations to the elapsed time when the tail is kept and no more than it when dropped, and every split takes
    /// some time.
    @Test func splitsAddUpForAMovingTrack() {
        var generator = SeededGenerator(state: 1_000)
        for _ in 0..<300 {
            var time = 0.0, distance = 0.0
            let track = (0..<Int.random(in: 1...60, using: &generator)).map { _ in
                time += Double(Int.random(in: 1...60, using: &generator))
                distance += Int.random(in: 0..<20, using: &generator) == 0
                    ? Double(Int.random(in: 1...3_000, using: &generator)) : Double(Int.random(in: 1...300, using: &generator))
                return reading(time, distance)
            }
            let splits = Splits.make(track: track, heartRate: [], start: origin)
            let tail = distance.truncatingRemainder(dividingBy: 1_000)
            let covered = tail >= 100 ? distance : distance - tail
            let meters = splits.reduce(0) { $0 + $1.meters }
            let seconds = splits.reduce(0) { $0 + $1.duration }
            #expect(abs(meters - covered) < 1e-6, "\(distance) m")
            #expect(splits.allSatisfy { $0.duration > 0 }, "\(splits.map(\.duration))")
            if tail >= 100 {
                #expect(abs(seconds - time) < 1e-3, "\(seconds) of \(time) s")
            } else {
                #expect(seconds <= time + 1e-3)
            }
        }
    }
}

struct FitnessEdgeTests {
    // MARK: RacePredictor

    /// Over real VO₂ max values, a higher VO₂ max is faster at every distance and a longer distance takes longer.
    @Test func timesFallAsVO2MaxRises() {
        for vo2Max in 20...85 {
            let times = RacePredictor.distances.map { RacePredictor.time(meters: $0.meters, vo2Max: Double(vo2Max)) }
            #expect(times == times.sorted() && Set(times).count == times.count, "VO₂ max \(vo2Max)")
            guard vo2Max < 85 else { continue }
            for (distance, time) in zip(RacePredictor.distances, times) {
                #expect(RacePredictor.time(meters: distance.meters, vo2Max: Double(vo2Max + 1)) < time,
                        "\(distance.name) from \(vo2Max) to \(vo2Max + 1)")
            }
        }
    }

    /// A VO₂ max of 0 or below isn't a measurement, and 0 m isn't a race: neither should give a time that looks
    /// like a real one (finite and positive).
    @Test(arguments: [(5_000.0, 0.0), (42_195, 0), (5_000, -5), (0, 50)])
    func noPlausibleTimeWithoutARealInput(meters: Double, vo2Max: Double) {
        let time = RacePredictor.time(meters: meters, vo2Max: vo2Max)
        withKnownIssue("A VO₂ max of 0 or below, or a distance of 0, shouldn't give a plausible race time (#249)") {
            #expect(!(time.isFinite && time > 0), "\(time) s")
        }
    }

    /// Watches estimate VO₂ max to about ±0.5. Within a factor of 2, these subtractions are exact (Sterbenz).
    @Test(arguments: [(50.0, 50.5, "Improving"), (50.5, 50, "Declining"), (50, 50.49, "Steady"), (50.49, 50, "Steady"), (50, 50, "Steady")])
    func trend(earlier: Double, latest: Double, word: String) {
        #expect(RacePredictor.trend(from: earlier, to: latest) == word)
    }

    // MARK: VO2MaxZones

    /// FRIEND covers 20–79: younger ages use the 20s row, older the 70s; each decade starts on its birthday.
    @Test(arguments: [(-5, 25), (0, 25), (19, 25), (20, 25), (29, 25), (30, 35), (69, 65), (70, 75), (79, 75), (80, 75), (110, 75)])
    func boundsPickTheDecade(age: Int, row: Int) {
        for sex in [BiologicalSex.male, .female] {
            #expect(VO2MaxZones.bounds(age: age, sex: sex) == VO2MaxZones.bounds(age: row, sex: sex), "\(sex) at \(age)")
        }
    }

    /// Each row rises from the 25th to the 90th percentile, and every percentile falls with each decade.
    @Test func boundsRiseInARowAndFallWithAge() {
        for sex in [BiologicalSex.male, .female] {
            let rows = stride(from: 25, through: 75, by: 10).map { VO2MaxZones.bounds(age: $0, sex: sex) }
            for row in rows {
                #expect(row.count == 4)
                #expect(zip(row, row.dropFirst()).allSatisfy { $0 < $1 }, "\(sex) \(row)")
            }
            for (younger, older) in zip(rows, rows.dropFirst()) {
                #expect(zip(younger, older).allSatisfy { $0 > $1 }, "\(sex) \(younger) → \(older)")
            }
        }
    }

    /// A value on a percentile starts the zone above it.
    @Test func zoneBounds() {
        let bounds = VO2MaxZones.bounds(age: 35, sex: .male)
        for (index, bound) in bounds.enumerated() {
            #expect(VO2MaxZones.zone(bound, bounds: bounds).rawValue == index + 1)
            #expect(VO2MaxZones.zone(bound.nextDown, bounds: bounds).rawValue == index)
        }
        #expect(VO2MaxZones.zone(0, bounds: bounds) == .poor)
        #expect(VO2MaxZones.zone(90, bounds: bounds) == .superior)
        #expect(VO2MaxZones.zone(45, bounds: []) == .poor)
    }

    @Test(arguments: [
        (VO2MaxZones.Zone.poor, DayRating.poor), (.fair, .fair), (.good, .good), (.excellent, .good), (.superior, .good),
    ])
    func zoneRating(zone: VO2MaxZones.Zone, rating: DayRating) {
        #expect(zone.rating == rating)
    }
}
