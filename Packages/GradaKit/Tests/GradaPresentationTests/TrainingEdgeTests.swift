import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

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

    // MARK: level, rating

    /// Gabbett 2016: sweet spot 0.8–1.3, danger from 1.5.
    @Test(arguments: [
        (0.79, Strain.Level.low, DayRating.fair), (0.8, .optimal, .good), (1.3, .optimal, .good),
        (1.31, .high, .fair), (1.49, .high, .fair), (1.5, .veryHigh, .poor), (Double.infinity, .veryHigh, .poor),
    ])
    func levelAndRatingThresholds(ratio: Double, level: Strain.Level, rating: DayRating) {
        #expect(Strain.level(ratio) == level)
        #expect(Strain.rating(ratio) == rating)
    }

    /// The word and the color always tell the same story: "Optimal" is green, "Very high" red, "Low" and "High"
    /// yellow. Every hundredth from 0 to 3, and the doubles either side of each bound.
    @Test func wordAndRatingAlwaysAgree() {
        let bounds = [0.8, 1.3, 1.5].flatMap { [$0.nextDown, $0, $0.nextUp] }
        for ratio in (0...300).map({ Double($0) / 100 }) + bounds + [0, .greatestFiniteMagnitude] {
            let expected: [String: DayRating] = ["Low": .fair, "Optimal": .good, "High": .fair, "Very high": .poor]
            let word = Strain.level(ratio).word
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
        #expect(shares.map { $0.allSatisfy { (0...1).contains($0) } } ?? true, "\(shares ?? [])")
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
        #expect(result == TrainingReadiness.Result(rating: .good, measured: 5, off: []))
        #expect(try #require(TrainingReadiness.status(Input(sleepScore: .good, recovering: false, loadRatio: 0.5))).rating == .good,
                "A low load leaves you fresh for hard training")
    }

    /// One step past each limit is off.
    @Test func justPastEachLimitIsOff() throws {
        var inputs: [(Input, TrainingReadiness.Factor)] = []
        var input = atLimits
        input.sleepScore = .poor
        inputs.append((input, .sleepScore))
        input = atLimits
        input.recovering = true
        inputs.append((input, .recovery))
        input = atLimits
        input.hrvStatus = .unbalanced
        inputs.append((input, .hrv(.unbalanced)))
        input = atLimits
        input.hrvStatus = .low
        inputs.append((input, .hrv(.low)))
        input = atLimits
        input.loadRatio = Strain.sweetSpot.upperBound.nextUp
        inputs.append((input, .load))
        input = atLimits
        input.recentSleep = 8 * 3600 - 1
        inputs.append((input, .recentSleep))
        for (input, factor) in inputs {
            let result = try #require(TrainingReadiness.status(input))
            #expect(result == TrainingReadiness.Result(rating: .fair, measured: 5, off: [factor]))
            #expect(result.inRange == 4)
            #expect(result.word == "Moderate")
        }
    }

    /// Several off: the first in the order sleep, recovery, HRV, load, short sleep, and how many more.
    @Test func reasonNamesTheFirstOff() throws {
        let all = Input(sleepScore: .poor, recovering: true, hrvStatus: .low, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(all)).reason == "Poor sleep · 4 more factors")
        let noSleep = Input(sleepScore: .good, recovering: true, hrvStatus: .low, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(noSleep)).reason == "Still recovering · 3 more factors")
        let fromHRV = Input(recovering: false, hrvStatus: .unbalanced, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(fromHRV)).reason == "HRV unbalanced · 2 more factors")
        let fromLoad = Input(sleepScore: .fair, hrvStatus: .balanced, loadRatio: 2, recentSleep: 5 * 3600)
        #expect(try #require(TrainingReadiness.status(fromLoad)).reason == "Load rising fast · 1 more factor")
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

struct FitnessEdgeTests {
    // MARK: RacePredictor

    /// Over real VO₂ max values, a higher VO₂ max is faster at every distance and a longer distance takes longer.
    @Test func timesFallAsVO2MaxRises() throws {
        for vo2Max in 20...85 {
            let times = RacePredictor.distances.compactMap { RacePredictor.time(meters: $0.meters, vo2Max: Double(vo2Max)) }
            #expect(times.count == RacePredictor.distances.count, "VO₂ max \(vo2Max)")
            #expect(times == times.sorted() && Set(times).count == times.count, "VO₂ max \(vo2Max)")
            guard vo2Max < 85 else { continue }
            for (distance, time) in zip(RacePredictor.distances, times) {
                #expect(try #require(RacePredictor.time(meters: distance.meters, vo2Max: Double(vo2Max + 1))) < time,
                        "\(distance.name) from \(vo2Max) to \(vo2Max + 1)")
            }
        }
    }

    /// A VO₂ max of 0 or below isn't a measurement (0 is a source's "no data"), and 0 m isn't a race: neither
    /// gives a time (#249).
    @Test(arguments: [(5_000.0, 0.0), (42_195, 0), (5_000, -5), (0, 50), (-1, 50)])
    func noPlausibleTimeWithoutARealInput(meters: Double, vo2Max: Double) {
        let time = RacePredictor.time(meters: meters, vo2Max: vo2Max)
        #expect(time == nil, "\(String(describing: time)) s")
    }

    /// Watches estimate VO₂ max to about ±0.5. Within a factor of 2, these subtractions are exact (Sterbenz).
    @Test(arguments: [(50.0, 50.5, RacePredictor.Trend.improving), (50.5, 50, .declining), (50, 50.49, .steady), (50.49, 50, .steady),
                      (50, 50, .steady)])
    func trend(earlier: Double, latest: Double, trend: RacePredictor.Trend) {
        #expect(RacePredictor.trend(from: earlier, to: latest) == trend)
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
