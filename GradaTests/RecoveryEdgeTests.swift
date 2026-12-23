import Foundation
import Testing
@testable import Grada

// Edge cases for the recovery calculators (#244): Baseline, Recovery, HRVStatus, Resources and the max heart rate.
// Each test states how the calculator should behave; where the code differs, the expectation is a known issue.

// MARK: - Baseline

struct BaselineEdgeTests {
    /// Mean 5; squared deviations 9+1+1+1+0+0+4+16 = 32, so the sample variance is 32/7.
    private let textbook: [Double] = [2, 4, 4, 4, 5, 5, 7, 9]
    private var textbookSD: Double { (32.0 / 7).squareRoot() }

    @Test func averageOfNothingIsNil() {
        #expect(Baseline.average([]) == nil)
    }

    @Test func averageOfOneValueIsThatValue() {
        #expect(Baseline.average([42.5]) == 42.5)
    }

    @Test func averageHandlesNegatives() {
        #expect(Baseline.average([-3, -1]) == -2)
        #expect(Baseline.average([-4, 4]) == 0)
    }

    @Test func sixValuesAreStillCalibrating() {
        let six: [Double] = [2, 4, 4, 4, 5, 5]
        #expect(Baseline.spread(history: six, minimumSD: 0) == nil)
        #expect(Baseline.normalRange(history: six, minimumHalfWidth: 0) == nil)
        #expect(Baseline.zScore(10, history: six, minimumSD: 1) == nil)
    }

    @Test func sevenValuesGiveAResult() {
        let seven: [Double] = [2, 4, 4, 4, 5, 5, 7]
        #expect(Baseline.spread(history: seven, minimumSD: 0) != nil)
        #expect(Baseline.normalRange(history: seven, minimumHalfWidth: 0) != nil)
        #expect(Baseline.zScore(10, history: seven, minimumSD: 1) != nil)
    }

    @Test func spreadUsesTheSampleVariance() throws {
        let spread = try #require(Baseline.spread(history: textbook, minimumSD: 0))
        #expect(spread.mean == 5)
        #expect(abs(spread.sd - textbookSD) < 1e-12)
    }

    @Test func normalRangeIsTwoSampleSDs() throws {
        let range = try #require(Baseline.normalRange(history: textbook, minimumHalfWidth: 0))
        #expect(abs(range.lowerBound - (5 - 2 * textbookSD)) < 1e-12)
        #expect(abs(range.upperBound - (5 + 2 * textbookSD)) < 1e-12)
    }

    @Test func constantHistoryUsesTheFloor() throws {
        let constant = Array(repeating: 10.0, count: 7)
        let spread = try #require(Baseline.spread(history: constant, minimumSD: 0.5))
        #expect(spread.mean == 10 && spread.sd == 0.5)
        #expect(Baseline.normalRange(history: constant, minimumHalfWidth: 1.5) == 8.5...11.5)
        #expect(Baseline.zScore(11, history: constant, minimumSD: 0.5) == 2)
    }

    /// An SD of 0 would divide by 0, so there is no z-score (#249).
    @Test(arguments: [0.0, -1.0])
    func zScoreIsNilWithoutSpread(_ floor: Double) {
        #expect(Baseline.zScore(11, history: Array(repeating: 10.0, count: 7), minimumSD: floor) == nil)
    }

    /// The real SD is about 2.138 (half-width about 4.276).
    @Test func largerFloorWinsSmallerDoesNot() throws {
        #expect(try #require(Baseline.spread(history: textbook, minimumSD: 3)).sd == 3)
        #expect(abs(try #require(Baseline.spread(history: textbook, minimumSD: 1)).sd - textbookSD) < 1e-12)
        #expect(Baseline.normalRange(history: textbook, minimumHalfWidth: 5) == 0...10)
        let narrowFloor = try #require(Baseline.normalRange(history: textbook, minimumHalfWidth: 4))
        #expect(abs(narrowFloor.upperBound - (5 + 2 * textbookSD)) < 1e-12)
    }

    @Test func zScoreSignFollowsTheMean() throws {
        #expect(abs(try #require(Baseline.zScore(9, history: textbook, minimumSD: 0)) - 4 / textbookSD) < 1e-12)
        #expect(abs(try #require(Baseline.zScore(1, history: textbook, minimumSD: 0)) + 4 / textbookSD) < 1e-12)
        #expect(try #require(Baseline.zScore(5, history: textbook, minimumSD: 0)) == 0)
    }

    @Test func zScoreIsFiniteForAVariedHistoryWithoutFloor() throws {
        #expect(try #require(Baseline.zScore(100, history: textbook, minimumSD: 0)).isFinite)
    }

    /// A z-score is shown or compared as a number, so it must never be NaN or infinite, whatever the floor: without
    /// any spread to measure against there is none (#249).
    @Test(arguments: [0.0, -1.0])
    func zScoreIsNeverNaNOrInfiniteForAConstantHistory(_ floor: Double) {
        let constant = Array(repeating: 10.0, count: 7)
        for value in [10.0, 11.0, 9.0] {
            let z = Baseline.zScore(value, history: constant, minimumSD: floor)
            #expect(z?.isFinite ?? true, "value \(value), floor \(floor): \(String(describing: z))")
        }
    }
}

// MARK: - Recovery

private let recoveryStatusCases: [([Recovery.Check.Kind], DayRating, String)] = [
    ([], .good, "Close to your normal"),
    ([.hrv], .fair, "HRV below baseline"),
    ([.sleep], .fair, "Short sleep"),
    ([.breathing], .fair, "Breathing rate up"),
    ([.restingHeartRate, .breathing], .poor, "Resting HR above baseline · 1 more factor"),
    ([.sleep, .breathing], .poor, "Short sleep · 1 more factor"),
    ([.hrv, .sleep], .poor, "HRV below baseline · 1 more factor"),
    ([.restingHeartRate, .sleep, .breathing], .poor, "Resting HR above baseline · 2 more factors"),
    ([.hrv, .restingHeartRate, .sleep, .breathing], .poor, "HRV below baseline · 3 more factors"),
]

private let sleepCases: [(TimeInterval, Bool)] = [(7 * 3600, false), (7 * 3600 - 1, true), (0, true), (12 * 3600, false)]

struct RecoveryEdgeTests {
    private let steadyHRV = Array(repeating: 60.0, count: 7)
    private let steadyRHR = Array(repeating: 50.0, count: 7)
    private let steadyBreathing = Array(repeating: 14.0, count: 7)

    private func input(hrv: Double? = nil, hrvHistory: [Double] = [], rhr: Double? = nil, rhrHistory: [Double] = [],
                       asleep: TimeInterval? = nil, breathing: Double? = nil, breathingHistory: [Double] = []) -> Recovery.Input {
        Recovery.Input(hrv: hrv, hrvHistory: hrvHistory, restingHeartRate: rhr, restingHeartRateHistory: rhrHistory,
                       asleep: asleep, respiratoryRate: breathing, respiratoryRateHistory: breathingHistory)
    }

    private func check(_ kind: Recovery.Check.Kind, in input: Recovery.Input) -> Recovery.Check? {
        Recovery.checks(input)?.first { $0.kind == kind }
    }

    // Nil while calibrating

    @Test func nilWithoutHRVAndRestingHeartRate() {
        #expect(Recovery.checks(input()) == nil)
        #expect(Recovery.status(input()) == nil)
        let sleepAndBreathing = input(asleep: 8 * 3600, breathing: 14, breathingHistory: steadyBreathing)
        #expect(Recovery.checks(sleepAndBreathing) == nil)
        #expect(Recovery.status(sleepAndBreathing) == nil)
    }

    @Test func nilWhileBothAreCalibrating() {
        let calibrating = input(hrv: 60, hrvHistory: Array(steadyHRV.prefix(6)), rhr: 50, rhrHistory: Array(steadyRHR.prefix(6)),
                                asleep: 8 * 3600)
        #expect(Recovery.status(calibrating) == nil)
    }

    @Test func hrvAloneGivesOneCheck() throws {
        let checks = try #require(Recovery.checks(input(hrv: 60, hrvHistory: steadyHRV)))
        #expect(checks.map(\.kind) == [.hrv])
    }

    // Zeros a source stores for "no reading"

    @Test(arguments: [0.0, -5.0])
    func nonPositiveHRVIsNotAReading(_ hrv: Double) throws {
        #expect(Recovery.checks(input(hrv: hrv, hrvHistory: steadyHRV)) == nil)
        let withRHR = try #require(Recovery.checks(input(hrv: hrv, hrvHistory: steadyHRV, rhr: 50, rhrHistory: steadyRHR)))
        #expect(withRHR.map(\.kind) == [.restingHeartRate])
    }

    @Test func zeroAndNegativeHRVNightsAreNotReadings() throws {
        let padded = try #require(check(.hrv, in: input(hrv: 60, hrvHistory: steadyHRV + [0, -3])))
        let clean = try #require(check(.hrv, in: input(hrv: 60, hrvHistory: steadyHRV)))
        #expect(padded.limit == clean.limit)
        // 6 real nights and some zeros: still calibrating, so HRV drops out.
        #expect(check(.hrv, in: input(hrv: 60, hrvHistory: Array(steadyHRV.prefix(6)) + [0])) == nil)
        #expect(Recovery.checks(input(hrv: 60, hrvHistory: Array(steadyHRV.prefix(6)) + [0, -1])) == nil)
        #expect(check(.hrv, in: input(hrv: 60, hrvHistory: [60, 62] + Array(repeating: 0, count: 20))) == nil)
    }

    /// Two real nights among zeros a source stored for "no reading": not enough to judge, so no limit.
    @Test func mostlyZeroRestingHeartRateHistoryGivesNoLimit() {
        let history: [Double] = Array(repeating: 0, count: 8) + [50, 52]
        let rhr = check(.restingHeartRate, in: input(rhr: 51, rhrHistory: history))
        #expect(rhr == nil, "limit \(String(describing: rhr?.limit))")
    }

    @Test func mostlyZeroBreathingHistoryGivesNoLimit() {
        let history: [Double] = Array(repeating: 0, count: 8) + [14, 15]
        let breathing = check(.breathing, in: input(rhr: 50, rhrHistory: steadyRHR, breathing: 14.5, breathingHistory: history))
        #expect(breathing == nil, "limit \(String(describing: breathing?.limit))")
    }

    /// Tonight's 0 is "no reading" too, as for HRV (#246).
    @Test func zeroRestingHeartRateAndBreathingAddNoCheck() throws {
        #expect(Recovery.checks(input(rhr: 0, rhrHistory: steadyRHR)) == nil)
        let checks = try #require(Recovery.checks(input(hrv: 60, hrvHistory: steadyHRV, rhr: 0, rhrHistory: steadyRHR,
                                                        breathing: 0, breathingHistory: steadyBreathing)))
        #expect(checks.map(\.kind) == [.hrv])
    }

    /// A night exactly at the history's mean is the most normal night there is.
    @Test func valueAtTheMeanIsNeverOff() throws {
        let hrvHistory: [Double] = [40, 45, 52, 60, 66, 75, 90, 38]
        let rhrHistory: [Double] = [48, 50, 55, 61, 47, 52, 58, 49]
        let breathingHistory: [Double] = [12, 13.5, 16, 14, 15.2, 12.8, 17]
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
        let geometricMean = exp(hrvHistory.map(log).reduce(0, +) / Double(hrvHistory.count))
        for hrv in [mean(hrvHistory), geometricMean] {
            #expect(try !#require(check(.hrv, in: input(hrv: hrv, hrvHistory: hrvHistory))).isOff)
        }
        #expect(try !#require(check(.restingHeartRate, in: input(rhr: mean(rhrHistory), rhrHistory: rhrHistory))).isOff)
        #expect(try !#require(check(.breathing, in: input(rhr: 50, rhrHistory: steadyRHR, breathing: mean(breathingHistory),
                                                            breathingHistory: breathingHistory))).isOff)
        #expect(try !#require(check(.restingHeartRate, in: input(rhr: 50, rhrHistory: steadyRHR))).isOff)
    }

    // HRV: one night against the log baseline, 1 SD in the fatigue direction

    /// Constant 60: the log SD is 0, so the 0.05 floor applies and the limit is 60 × e^−0.05 ≈ 57.074.
    @Test func hrvLimitWithConstantHistory() throws {
        let hrv = try #require(check(.hrv, in: input(hrv: 60, hrvHistory: steadyHRV)))
        #expect(abs(hrv.limit - 60 * exp(-0.05)) < 1e-9)
        #expect(hrv.higherIsBetter)
        #expect(try #require(check(.hrv, in: input(hrv: hrv.limit - 1e-6, hrvHistory: steadyHRV))).isOff)
        #expect(try !#require(check(.hrv, in: input(hrv: hrv.limit + 1e-6, hrvHistory: steadyHRV))).isOff)
        #expect(try !#require(check(.hrv, in: input(hrv: hrv.limit, hrvHistory: steadyHRV))).isOff, "Exactly 1 SD isn't past it")
    }

    /// Logs four at 4.1 and four at 3.9: mean 4, squared deviations 8 × 0.01, sample SD √(0.08/7) ≈ 0.107 > 0.05.
    @Test func hrvLimitWithRealSpread() throws {
        let history = Array(repeating: exp(4.1), count: 4) + Array(repeating: exp(3.9), count: 4)
        let hrv = try #require(check(.hrv, in: input(hrv: 50, hrvHistory: history)))
        #expect(abs(hrv.limit - exp(4 - (0.08 / 7).squareRoot())) < 1e-9)
    }

    @Test func onlyTheFatigueDirectionIsFlagged() throws {
        #expect(try !#require(check(.hrv, in: input(hrv: 600, hrvHistory: steadyHRV))).isOff)
        #expect(try !#require(check(.restingHeartRate, in: input(rhr: 20, rhrHistory: steadyRHR))).isOff)
    }

    // Resting heart rate

    /// Constant 50: SD 0, so the 3 bpm floor gives a limit of 53.
    @Test func restingHeartRateFloor() throws {
        let rhr = try #require(check(.restingHeartRate, in: input(rhr: 53, rhrHistory: steadyRHR)))
        #expect(rhr.limit == 53)
        #expect(!rhr.isOff)
        #expect(try #require(check(.restingHeartRate, in: input(rhr: 53.5, rhrHistory: steadyRHR))).isOff)
    }

    /// Deviations −5, −5, −5, 0, 5, 5, 5: mean 50, squared deviations 150, sample variance 150/6 = 25, SD 5.
    @Test func restingHeartRateWithRealSpread() throws {
        let history: [Double] = [45, 45, 45, 50, 55, 55, 55]
        let rhr = try #require(check(.restingHeartRate, in: input(rhr: 55, rhrHistory: history)))
        #expect(rhr.limit == 55)
        #expect(!rhr.isOff)
        #expect(try #require(check(.restingHeartRate, in: input(rhr: 55.5, rhrHistory: history))).isOff)
    }

    // Sleep: at least 7 hours (AASM/SRS)

    @Test(arguments: sleepCases)
    func sleepAgainstSevenHours(_ asleep: TimeInterval, off: Bool) throws {
        let sleep = try #require(check(.sleep, in: input(rhr: 50, rhrHistory: steadyRHR, asleep: asleep)))
        #expect(sleep.limit == 7 * 3600)
        #expect(sleep.isOff == off)
    }

    @Test func missingSleepAddsNoCheck() throws {
        #expect(try #require(Recovery.checks(input(rhr: 50, rhrHistory: steadyRHR, asleep: nil))).map(\.kind) == [.restingHeartRate])
    }

    // Breathing

    @Test func breathingNeedsSevenNights() throws {
        let checks = try #require(Recovery.checks(input(rhr: 50, rhrHistory: steadyRHR, breathing: 20,
                                                        breathingHistory: Array(steadyBreathing.prefix(6)))))
        #expect(checks.map(\.kind) == [.restingHeartRate])
    }

    /// Constant 14: SD 0, so the half-width is the 1 breath floor and the upper bound is 15.
    @Test func breathingUpperBound() throws {
        func breathing(_ rate: Double) throws -> Recovery.Check {
            try #require(check(.breathing, in: input(rhr: 50, rhrHistory: steadyRHR, breathing: rate, breathingHistory: steadyBreathing)))
        }
        #expect(try breathing(15).limit == 14 + QuantityMetric.respiratoryRate.minimumHalfWidth)
        #expect(try !breathing(15).isOff, "Equal to the upper bound isn't off")
        #expect(try breathing(15.01).isOff)
        #expect(try !breathing(10).isOff, "A drop isn't flagged")
    }

    @Test func checksFollowTheNamedOrder() throws {
        let checks = try #require(Recovery.checks(input(hrv: 60, hrvHistory: steadyHRV, rhr: 50, rhrHistory: steadyRHR,
                                                        asleep: 8 * 3600, breathing: 14, breathingHistory: steadyBreathing)))
        #expect(checks.map(\.kind) == [.hrv, .restingHeartRate, .sleep, .breathing])
    }

    // Status

    /// In range: HRV 60 (limit ≈ 57.07), resting 50 (limit 53), 8 h asleep, breathing 14 (limit 15). Off: HRV 50,
    /// resting 60, 5 h asleep, breathing 17.
    @Test(arguments: recoveryStatusCases)
    func statusCountsOffInputs(_ off: [Recovery.Check.Kind], rating: DayRating, reason: String) throws {
        let result = try #require(Recovery.status(input(
            hrv: off.contains(.hrv) ? 50 : 60, hrvHistory: steadyHRV,
            rhr: off.contains(.restingHeartRate) ? 60 : 50, rhrHistory: steadyRHR,
            asleep: off.contains(.sleep) ? 5 * 3600 : 8 * 3600,
            breathing: off.contains(.breathing) ? 17 : 14, breathingHistory: steadyBreathing)))
        #expect(result == Recovery.Result(rating: rating, measured: 4, off: off))
        #expect(result.inRange == 4 - off.count)
        #expect(result.reason == reason)
    }

    @Test func measuredCountsOnlyJudgedInputs() throws {
        // HRV still calibrating, breathing without history: resting HR and sleep are measured.
        let result = try #require(Recovery.status(input(hrv: 40, hrvHistory: [60, 60], rhr: 60, rhrHistory: steadyRHR,
                                                        asleep: 8 * 3600, breathing: 30)))
        #expect(result == Recovery.Result(rating: .fair, measured: 2, off: [.restingHeartRate]))
        #expect(result.inRange == 1)
    }
}

// MARK: - HRV Status

private let hrvStateCases: [(Double, HRVStatus.State)] = [
    (0.0249, .balanced), (-0.0249, .balanced),
    (0.0251, .unbalanced), (-0.0251, .unbalanced),
    (-0.03, .unbalanced), (-0.0499, .unbalanced),
    (-0.0501, .low), (-0.06, .low), (-1.0, .low),
    (0.06, .unbalanced), (1.0, .unbalanced),
]

private let hrvRatingCases: [(HRVStatus.State, DayRating)] = [(.balanced, .good), (.unbalanced, .fair), (.low, .poor)]

struct HRVStatusEdgeTests {
    private let steady = Array(repeating: Double?(50), count: 20)

    private func status(window: [Double?], baseline: [Double?]? = nil) -> HRVStatus.Result? {
        let nights = (baseline ?? steady) + window
        return HRVStatus.status(nights: nights, endingAt: nights.count - 1)
    }

    private func week(_ value: Double) -> [Double?] { Array(repeating: value, count: 7) }

    @Test func nilForImpossibleEnds() {
        #expect(HRVStatus.status(nights: [], endingAt: 0) == nil)
        #expect(HRVStatus.status(nights: [], endingAt: 6) == nil)
        let nights = steady + week(50)
        #expect(HRVStatus.status(nights: nights, endingAt: 5) == nil, "Window would start before the first night")
        #expect(HRVStatus.status(nights: nights, endingAt: nights.count) == nil)
        #expect(HRVStatus.status(nights: nights, endingAt: -1) == nil)
        #expect(HRVStatus.status(nights: nights, endingAt: nights.count - 1) != nil)
    }

    @Test func fourteenBaselineNightsAreEnough() {
        #expect(status(window: week(50), baseline: Array(repeating: 50, count: 14)) != nil)
    }

    @Test func nilAndZeroBaselineNightsDontCount() {
        #expect(status(window: week(50), baseline: Array(repeating: 50, count: 13) + [nil]) == nil)
        #expect(status(window: week(50), baseline: Array(repeating: 50, count: 13) + [0]) == nil)
        #expect(status(window: week(50), baseline: Array(repeating: 50, count: 13) + [-4]) == nil)
    }

    @Test func threeWindowNightsAreEnough() {
        #expect(status(window: [50, nil, 50, nil, 50, nil, nil]) != nil)
        #expect(status(window: [50, 0, 50, nil, nil, nil, nil]) == nil)
        #expect(status(window: [50, 0, 50, -1, nil, nil, nil]) == nil)
    }

    /// 10 older nights, then the 60 baseline nights, the 7-night window, and 3 nights after `end`.
    @Test func baselineIsOnlyTheSixtyNightsBeforeTheWindow() throws {
        let baseline: [Double?] = (0..<60).map { $0.isMultiple(of: 3) ? 45 : 55 }
        let window: [Double?] = [48, 50, nil, 52, 47, 49, 51]
        func result(older: [Double?], later: [Double?]) -> HRVStatus.Result? {
            let nights = older + baseline + window
            return HRVStatus.status(nights: nights + later, endingAt: nights.count - 1)
        }
        let reference = try #require(result(older: [], later: []))
        #expect(result(older: Array(repeating: 200, count: 10), later: []) == reference)
        #expect(result(older: Array(repeating: 10, count: 10), later: []) == reference)
        #expect(result(older: [], later: [5, 500, nil]) == reference)
    }

    /// Constant 50: log SD 0, so the 0.05 floor applies; balanced within ±0.5 SD = ±0.025 (Le Meur), low past
    /// −1 SD = −0.05 (Plews), on the log scale.
    @Test func baselineBandWithTheFloor() throws {
        let result = try #require(status(window: week(50)))
        #expect(result.state == .balanced)
        #expect(abs(result.baseline.lowerBound - 50 * exp(-0.025)) < 1e-9)
        #expect(abs(result.baseline.upperBound - 50 * exp(0.025)) < 1e-9)
    }

    @Test(arguments: hrvStateCases)
    func stateByLogDistance(_ logDistance: Double, state: HRVStatus.State) throws {
        #expect(try #require(status(window: week(50 * exp(logDistance)))).state == state)
    }

    /// ln 40 + ln 60 + ln 90 = ln 216000 = 3 ln 60.
    @Test func averageIsTheGeometricMean() throws {
        let result = try #require(status(window: [40, nil, 60, nil, 90, nil, nil]))
        #expect(abs(result.average - 60) < 1e-9)
    }

    /// Alternating 40 and 80: geometric mean √3200 ≈ 56.57, log SD ≈ 0.355, well above the floor.
    @Test func baselineRangeContainsTheGeometricMean() throws {
        let baseline: [Double?] = (0..<20).map { $0.isMultiple(of: 2) ? 40 : 80 }
        let result = try #require(status(window: week(56), baseline: baseline))
        #expect(result.baseline.lowerBound < result.baseline.upperBound)
        #expect(result.baseline.contains(3200.0.squareRoot()))
        #expect(abs(result.baseline.lowerBound * result.baseline.upperBound - 3200) < 1e-6, "Symmetric on the log scale")
    }

    @Test(arguments: hrvRatingCases)
    func stateRating(_ state: HRVStatus.State, rating: DayRating) {
        #expect(state.rating == rating)
    }
}

// MARK: - Resources

/// Deterministic generator (SplitMix64) for the property checks.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let causeCases: [(Double, Resources.Cause)] = [
    (40, .rest), (50, .rest), (52, .rest), (55, .awake), (79, .awake), (80, .raisedHeartRate), (150, .raisedHeartRate),
    (250, .raisedHeartRate),
]

private let ratingCases: [(Int, DayRating)] = [(100, .good), (67, .good), (150, .good), (66, .fair), (34, .fair), (33, .poor),
                                               (0, .poor), (-5, .poor)]

private let badHeartRateRanges: [(Double, Double)] = [(150, 120), (60, 60), (60, 50)]

struct ResourcesEdgeTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func minutes(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
    private func hours(_ value: Double) -> Date { start.addingTimeInterval(value * 3600) }

    /// Resting 50 and max 150, so the heart rate reserve is 100 and each bpm above resting is 1%.
    private func run(minutes length: Double, heartRate: [TimedValue] = [], sleep: [SleepPeriod] = [],
                     unstagedCharges: [Date: Double] = [:], workouts: [DateInterval] = [],
                     resting: Double = 50, max: Double = 150, startLevel: Double = 50) -> [Resources.Step] {
        Resources.steps(interval: DateInterval(start: start, end: minutes(length)), heartRate: heartRate, sleep: sleep,
                        unstagedCharges: unstagedCharges, workouts: workouts, restingHeartRate: resting,
                        maxHeartRate: max, startLevel: startLevel)
    }

    /// The single step of a zero-length interval, with an optional reading at its start.
    private func firstStep(bpm: Double?, sleep: [SleepPeriod] = [], workouts: [DateInterval] = [],
                           unstagedCharges: [Date: Double] = [:], startLevel: Double = 50) throws -> Resources.Step {
        let heartRate = bpm.map { [TimedValue(date: start, value: $0)] } ?? []
        return try #require(run(minutes: 0, heartRate: heartRate, sleep: sleep, unstagedCharges: unstagedCharges,
                                workouts: workouts, startLevel: startLevel).first)
    }

    /// One hour of a constant heart rate, a reading every 5 minutes, from level 50.
    private func hourAt(_ bpm: Double, sleep: SleepStage? = nil, workout: Bool = false) -> Double {
        let heartRate = stride(from: 0.0, to: 60, by: 5).map { TimedValue(date: minutes($0), value: bpm) }
        let steps = run(minutes: 60, heartRate: heartRate, sleep: sleep.map { [night($0)] } ?? [],
                        workouts: workout ? [hourWorkout] : [])
        return steps.last!.level
    }

    private func night(_ stage: SleepStage?, from: Double = 0, to: Double = 60) -> SleepPeriod {
        SleepPeriod(start: minutes(from), end: minutes(to), stage: stage)
    }

    private var hourWorkout: DateInterval { DateInterval(start: start, duration: 3600) }

    // Steps and dates

    @Test func zeroLengthIntervalGivesOneStep() throws {
        let steps = run(minutes: 0, startLevel: 42)
        #expect(steps.count == 1)
        #expect(steps.first?.date == start)
        #expect(steps.first?.level == 42)
    }

    @Test func oneHourGivesThirteenStepsFiveMinutesApart() {
        let steps = run(minutes: 60, startLevel: 37)
        #expect(steps.count == 13)
        #expect(steps.map(\.date) == (0...12).map { minutes(Double($0) * 5) })
        #expect(steps.first?.level == 37)
    }

    @Test func beingAwakeWithoutReadingsDrains() throws {
        let steps = run(minutes: 60)
        #expect(steps.allSatisfy { $0.cause == .awake })
        #expect(steps.dropLast().allSatisfy { $0.change < 0 })
        #expect(try #require(steps.last).level < 50)
    }

    // What the heart rate means

    /// Share of reserve = (bpm − 50) / 100: charging rest up to about 3.4% (the ramp from 2% to 8% crosses 0 there,
    /// #247), raised from 30% (light intensity, `DayIntensity`).
    @Test(arguments: causeCases)
    func heartRatePicksTheCause(_ bpm: Double, cause: Resources.Cause) throws {
        let step = try firstStep(bpm: bpm)
        #expect(step.cause == cause)
        switch cause {
        case .rest: #expect(step.change > 0)
        case .awake, .raisedHeartRate: #expect(step.change < 0)
        default: break
        }
    }

    /// Awake, a higher heart rate never leaves a higher level; asleep, a calmer heart never charges less.
    @Test func higherHeartRateNeverLeavesAHigherLevel() {
        let awake = stride(from: 30.0, through: 220, by: 1).map { hourAt($0) }
        #expect(zip(awake, awake.dropFirst()).allSatisfy { $0 >= $1 })
        let asleep = stride(from: 30.0, through: 150, by: 1).map { hourAt($0, sleep: .core) }
        #expect(zip(asleep, asleep.dropFirst()).allSatisfy { $0 >= $1 })
        let working = stride(from: 30.0, through: 220, by: 1).map { hourAt($0, workout: true) }
        #expect(zip(working, working.dropFirst()).allSatisfy { $0 >= $1 })
    }

    /// One more beat per minute for an hour never moves the level by more than a point.
    @Test func oneBeatNeverMakesALargeJump() {
        func jumps(_ level: (Double) -> Double, _ range: ClosedRange<Double>) -> [String] {
            stride(from: range.lowerBound, to: range.upperBound, by: 1).compactMap { bpm in
                let jump = abs(level(bpm) - level(bpm + 1))
                return jump > 1 ? "\(bpm)→\(bpm + 1): \(jump)" : nil
            }
        }
        #expect(jumps({ hourAt($0, workout: true) }, 30...220).isEmpty)
        let awake = jumps({ hourAt($0) }, 30...220)
        #expect(awake.isEmpty, "\(awake)")
        let asleep = jumps({ hourAt($0, sleep: .core) }, 30...150)
        #expect(asleep.isEmpty, "\(asleep)")
        let deep = jumps({ hourAt($0, sleep: .deep) }, 30...150)
        #expect(deep.isEmpty, "Deep sleep charges the most, so its slope is the steepest: \(deep)")
    }

    /// Awake: the rest charge up to 2% of reserve, the calm drain from 8% to 30%, linear in between: centred on the
    /// former 5% edge so an ordinary day's balance (#243) is unchanged (#247).
    @Test func awakeChangeRampsFromRestToCalm() throws {
        let rest = try firstStep(bpm: 52).change, calm = try firstStep(bpm: 58).change
        #expect(rest > 0 && calm < 0)
        #expect(abs(try firstStep(bpm: 40).change - rest) < 1e-12)
        #expect(abs(try firstStep(bpm: 79).change - calm) < 1e-12)
        let midway = try firstStep(bpm: 55).change
        #expect(abs(midway - (rest + calm) / 2) < 1e-12)
    }

    /// Asleep: ×1.2 at or below resting, ×1 from resting + 5 to + 10, ×0.5 from resting + 20, linear in between (#247).
    @Test func sleepFactorHasFlatStretches() throws {
        func charge(_ bpm: Double) throws -> Double { try firstStep(bpm: bpm, sleep: [night(.core)]).change }
        let unknown = try firstStep(bpm: nil, sleep: [night(.core)]).change
        #expect(abs(try charge(40) - 1.2 * unknown) < 1e-12)
        #expect(abs(try charge(50) - 1.2 * unknown) < 1e-12)
        #expect(abs(try charge(55) - unknown) < 1e-12)
        #expect(abs(try charge(60) - unknown) < 1e-12)
        #expect(abs(try charge(65) - 0.75 * unknown) < 1e-12)
        #expect(abs(try charge(70) - 0.5 * unknown) < 1e-12)
        #expect(abs(try charge(120) - 0.5 * unknown) < 1e-12)
    }

    @Test func workoutIsAWorkoutWhateverTheHeartRate() throws {
        for bpm in [nil, 40, 80, 150, 250] as [Double?] {
            let step = try firstStep(bpm: bpm, workouts: [hourWorkout])
            #expect(step.cause == .workout)
            #expect(step.change < 0)
        }
    }

    /// Without heart rate a workout drains more than being awake and less than one at max heart rate.
    @Test func workoutWithoutHeartRateIsInBetween() throws {
        let unknown = try firstStep(bpm: nil, workouts: [hourWorkout]).change
        let awake = try firstStep(bpm: nil).change
        let flatOut = try firstStep(bpm: 150, workouts: [hourWorkout]).change
        #expect(unknown < awake)
        #expect(unknown > flatOut)
    }

    /// A restless night, heart rate well above resting, charges less than a calm one.
    @Test func restlessSleepChargesLess() throws {
        let calm = try firstStep(bpm: 50, sleep: [night(.core)])
        let restless = try firstStep(bpm: 80, sleep: [night(.core)])
        #expect(calm.cause == .sleep && restless.cause == .sleep)
        #expect(calm.change > restless.change && restless.change > 0)
    }

    @Test func asleepStagesChargeAndAwakeInBedDoesNot() throws {
        for stage in [SleepStage.deep, .core, .rem, nil] as [SleepStage?] {
            #expect(try firstStep(bpm: nil, sleep: [night(stage)]).change > 0)
        }
        let awake = try firstStep(bpm: nil, sleep: [night(.awake)])
        let awakeOutOfBed = try firstStep(bpm: nil).change
        #expect(awake.change <= 0 && awake.change > awakeOutOfBed)
    }

    // Heart rate gaps

    @Test func readingIsNotUsedAnHourLater() {
        let steps = run(minutes: 60, heartRate: [TimedValue(date: start, value: 150)], startLevel: 100)
        #expect(steps[1].cause == .raisedHeartRate)
        #expect(steps[12].cause == .awake)
    }

    @Test func readingJustBeforeTheIntervalCarriesIn() {
        let steps = run(minutes: 0, heartRate: [TimedValue(date: minutes(-5), value: 50)])
        #expect(steps.first?.cause == .rest)
    }

    /// Watches and merged sources can deliver readings out of order; the order must not change the result.
    @Test(arguments: [3, 8, 21] as [UInt64])
    func unsortedReadingsGiveTheSameTimeline(_ seed: UInt64) {
        var random = SeededGenerator(state: seed)
        let sorted = mixedHeartRate(&random)
        let shuffled = sorted.shuffled(using: &random)
        let workouts = [DateInterval(start: hours(10), duration: 3600)]
        let sleep = [night(.core, from: 0, to: 7 * 60)]
        func levels(_ heartRate: [TimedValue]) -> [TimedValue] {
            Resources.timeline(interval: DateInterval(start: start, duration: 24 * 3600), heartRate: heartRate, sleep: sleep,
                               workouts: workouts, restingHeartRate: 50, maxHeartRate: 150)
        }
        let expected = levels(sorted), actual = levels(shuffled)
        #expect(actual == expected)
    }

    @Test func overlappingSleepOrderDoesNotMatter() throws {
        let deepFirst = try firstStep(bpm: nil, sleep: [night(.deep), night(.rem)]).change
        let remFirst = try firstStep(bpm: nil, sleep: [night(.rem), night(.deep)]).change
        #expect(deepFirst == remFirst)
    }

    /// The overlapping sleep period, its charge without heart rate, in both orders (#248).
    private func overlapCharge(_ periods: [SleepPeriod], unstagedCharges: [Date: Double] = [:]) throws -> [Double] {
        try [periods, periods.reversed()].map {
            try firstStep(bpm: nil, sleep: $0, unstagedCharges: unstagedCharges).change
        }
    }

    /// Of two staged periods, the one that started later decides: deep from 0, REM from 0 − 30 min (#248).
    @Test func laterStartedStagedSleepWins() throws {
        let charges = try overlapCharge([night(.rem, from: -30), night(.deep)])
        let deep = try firstStep(bpm: nil, sleep: [night(.deep)]).change
        #expect(charges == [deep, deep])
    }

    /// A staged period wins over an unstaged one, even one that started later (#248).
    @Test func stagedSleepWinsOverUnstaged() throws {
        let charges = try overlapCharge([night(.rem, from: -30), night(nil)], unstagedCharges: [start: 1.2])
        let rem = try firstStep(bpm: nil, sleep: [night(.rem)]).change
        #expect(charges == [rem, rem])
    }

    /// Periods that started together: the one that charges less decides (#248).
    @Test func sleepStartedTogetherChargesTheLower() throws {
        let charges = try overlapCharge([night(.deep), night(.rem)])
        let rem = try firstStep(bpm: nil, sleep: [night(.rem)]).change
        #expect(charges == [rem, rem])
    }

    // Holding within 0–100

    @Test func capReportsTheChangeApplied() {
        let steps = run(minutes: 5, sleep: [night(.deep)], startLevel: 99.5)
        #expect(steps.map(\.level) == [99.5, 100])
        #expect(steps[0].change == 0.5)
    }

    @Test func emptyStaysEmptyWhileAwake() {
        let empty = run(minutes: 15, startLevel: 0)
        #expect(empty.allSatisfy { $0.level == 0 && $0.change == 0 })
    }

    @Test func fullDayAtMaxEffortNeverGoesBelowZero() {
        let day = DateInterval(start: start, duration: 24 * 3600)
        let heartRate = stride(from: 0, to: 24 * 3600, by: Resources.step).map { TimedValue(date: start.addingTimeInterval($0), value: 150) }
        let steps = run(minutes: 24 * 60, heartRate: heartRate, workouts: [day], startLevel: 100)
        #expect(steps.allSatisfy { $0.level >= 0 && $0.level <= 100 })
    }

    @Test(arguments: [150.0, -10.0])
    func levelStaysInRangeWhateverTheStartLevel(_ startLevel: Double) {
        var random = SeededGenerator(state: 5)
        for steps in [run(minutes: 60, startLevel: startLevel), run(minutes: 60, sleep: [night(.deep)], startLevel: startLevel),
                      mixedDay(&random, startLevel: startLevel)] {
            #expect(steps.dropFirst().allSatisfy { (0...100).contains($0.level) })
            #expect(steps.first.map { (0...100).contains($0.level) } == true, "\(String(describing: steps.first?.level))")
        }
    }

    // Invariants over a pseudo-random day

    /// Readings every 5 minutes over 24 hours, with random drop-outs and none 13:00–14:00.
    private func mixedHeartRate(_ random: inout SeededGenerator) -> [TimedValue] {
        stride(from: 0.0, to: 24 * 60, by: 5).compactMap { minute -> TimedValue? in
            guard Double.random(in: 0..<1, using: &random) > 0.15, !(13 * 60..<14 * 60).contains(minute) else { return nil }
            let bpm = minute < 7 * 60 ? Double.random(in: 40...75, using: &random) : Double.random(in: 40...200, using: &random)
            return TimedValue(date: minutes(minute), value: bpm)
        }
    }

    /// Sleep 0–7 h in random 30-minute stages, workouts 10:00–11:00 and 18:00–18:40, and `mixedHeartRate`.
    private func mixedDay(_ random: inout SeededGenerator, resting: Double = 50, max: Double = 150,
                          startLevel: Double = 50) -> [Resources.Step] {
        let stages: [SleepStage?] = [.deep, .core, .rem, .awake, nil]
        let sleep = stride(from: 0.0, to: 7 * 60, by: 30).map { night(stages.randomElement(using: &random)!, from: $0, to: $0 + 30) }
        let workouts = [DateInterval(start: hours(10), duration: 3600), DateInterval(start: hours(18), duration: 40 * 60)]
        return run(minutes: 24 * 60, heartRate: mixedHeartRate(&random), sleep: sleep, workouts: workouts,
                   resting: resting, max: max, startLevel: startLevel)
    }

    @Test(arguments: [1, 2, 3, 42, 2026] as [UInt64])
    func mixedDayInvariants(_ seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        let steps = mixedDay(&random)
        #expect(steps.count == 24 * 12 + 1)
        #expect(steps.allSatisfy { (0...100).contains($0.level) })
        for (step, next) in zip(steps, steps.dropFirst()) {
            #expect(abs(step.level + step.change - next.level) < 1e-9)
        }
        let first = try #require(steps.first), last = try #require(steps.last)
        let whole = Resources.contributions(steps, from: start)
        #expect(abs(whole.values.reduce(0, +) - (last.level - first.level)) < 1e-6)

        let atNoon = try #require(steps.first { $0.date == hours(12) })
        let afternoon = Resources.contributions(steps, from: hours(12))
        #expect(abs(afternoon.values.reduce(0, +) - (last.level - atNoon.level)) < 1e-6)
    }

    @Test func contributionsOfNothing() throws {
        #expect(Resources.contributions([], from: start).isEmpty)
        var random = SeededGenerator(state: 7)
        let steps = mixedDay(&random)
        let last = try #require(steps.last)
        #expect(Resources.contributions(steps, from: last.date.addingTimeInterval(1)).isEmpty)
        #expect(Resources.contributions(steps, from: last.date).isEmpty, "The last step's change lies beyond the run")
    }

    @Test func timelineIsTheLevelsOfSteps() {
        let interval = DateInterval(start: start, duration: 6 * 3600)
        let heartRate = stride(from: 0, to: 6 * 3600, by: 600.0).map { TimedValue(date: start.addingTimeInterval($0), value: 60 + $0 / 200) }
        let sleep = [night(.deep, from: 0, to: 60), night(nil, from: 60, to: 120)]
        let workouts = [DateInterval(start: minutes(200), duration: 1800)]
        let unstaged = [minutes(60): 1.1]
        let timeline = Resources.timeline(interval: interval, heartRate: heartRate, sleep: sleep, unstagedCharges: unstaged,
                                          workouts: workouts, restingHeartRate: 50, maxHeartRate: 150, startLevel: 30)
        let steps = Resources.steps(interval: interval, heartRate: heartRate, sleep: sleep, unstagedCharges: unstaged,
                                    workouts: workouts, restingHeartRate: 50, maxHeartRate: 150, startLevel: 30)
        #expect(timeline == steps.map { TimedValue(date: $0.date, value: $0.level) })
    }

    // What the level means to the user: 0% is empty

    /// Resting 55, max 185 (reserve 130). Day `k` starts at hour 24k: `sleepHours` of staged sleep (15% deep, 60% core,
    /// 25% REM, at 58 bpm), then awake at 81 bpm (20% of reserve) with 13–14 and 18–19 h raised to 107 (40%).
    /// `workout` is (start hour, length in hours, bpm).
    private func ordinaryDays(_ days: Int, sleepHours: (Int) -> Double = { _ in 8 },
                              workout: (Int) -> (Double, Double, Double)? = { _ in nil },
                              resting: Double = 55, max: Double = 185, startLevel: Double = 50) -> [Resources.Step] {
        var sleep: [SleepPeriod] = [], workouts: [DateInterval] = []
        for day in 0..<days {
            let bed = Double(24 * day), length = sleepHours(day)
            if length > 0 {
                let deepEnd = bed + length * 0.15, coreEnd = bed + length * 0.75
                sleep += [SleepPeriod(start: hours(bed), end: hours(deepEnd), stage: .deep),
                          SleepPeriod(start: hours(deepEnd), end: hours(coreEnd), stage: .core),
                          SleepPeriod(start: hours(coreEnd), end: hours(bed + length), stage: .rem)]
            }
            if let session = workout(day) {
                workouts.append(DateInterval(start: hours(bed + session.0), duration: session.1 * 3600))
            }
        }
        func bpm(at date: Date) -> Double {
            let seconds = date.timeIntervalSince(start)
            let day = Int(seconds / 86400), hour = seconds / 3600 - Double(24 * day)
            if sleep.contains(where: { $0.start <= date && date < $0.end }) { return 58 }
            if let session = workout(day), hour >= session.0, hour < session.0 + session.1 { return session.2 }
            return (13..<14).contains(hour) || (18..<19).contains(hour) ? 107 : 81
        }
        let heartRate = stride(from: 0.0, to: Double(24 * days) * 3600, by: Resources.step).map { seconds in
            TimedValue(date: start.addingTimeInterval(seconds), value: bpm(at: start.addingTimeInterval(seconds)))
        }
        return Resources.steps(interval: DateInterval(start: start, duration: Double(24 * days) * 3600), heartRate: heartRate,
                               sleep: sleep, workouts: workouts, restingHeartRate: resting, maxHeartRate: max,
                               startLevel: startLevel)
    }

    private func level(_ steps: [Resources.Step], at hour: Double) throws -> Double {
        try #require(steps.first { $0.date == hours(hour) }).level
    }

    @Test func ordinaryDayWakesNearFullAndNeverEmpties() throws {
        let steps = ordinaryDays(3)
        let wake = try level(steps, at: 48 + 8)
        #expect(wake >= 85, "\(wake)")
        let evening = try level(steps, at: 48 + 8 + 16)
        #expect(evening >= 10, "\(evening)")
        #expect(steps.allSatisfy { $0.level > 0 })
    }

    @Test(arguments: [0.0, 20, 30, 60, 84])
    func nightLeavesTheLevelHigher(_ startLevel: Double) throws {
        for length in [1.0, 8] {
            let steps = ordinaryDays(1, sleepHours: { _ in length }, startLevel: startLevel)
            #expect(try level(steps, at: length) > startLevel, "\(length) h from \(startLevel)")
        }
    }

    @Test func hardDayEndsLowerThanAnOrdinaryDay() throws {
        let ordinary = ordinaryDays(3)
        let hard = ordinaryDays(3, sleepHours: { $0 == 2 ? 5 : 8 }, workout: { $0 == 2 ? (9, 1, 170) : nil })
        #expect(try level(hard, at: 71) < level(ordinary, at: 71))
    }

    @Test func moreSleepNeverLeavesALowerLevel() throws {
        let ends = try [0.0, 2, 4, 5, 6, 7, 8, 9, 10].map { hoursAsleep in
            try level(ordinaryDays(3, sleepHours: { $0 == 2 ? hoursAsleep : 8 }), at: 71)
        }
        #expect(zip(ends, ends.dropFirst()).allSatisfy { $0 <= $1 }, "\(ends)")
    }

    @Test func harderOrLongerWorkoutNeverLeavesAHigherLevel() throws {
        let byHeartRate = try [60.0, 90, 120, 150, 170, 185, 200].map { bpm in
            try level(ordinaryDays(3, workout: { $0 == 2 ? (9, 1, bpm) : nil }), at: 71)
        }
        #expect(zip(byHeartRate, byHeartRate.dropFirst()).allSatisfy { $0 >= $1 }, "\(byHeartRate)")
        let byLength = try [0.25, 0.5, 1, 2, 3].map { length in
            try level(ordinaryDays(3, workout: { $0 == 2 ? (9, length, 150) : nil }), at: 71)
        }
        #expect(zip(byLength, byLength.dropFirst()).allSatisfy { $0 >= $1 }, "\(byLength)")
        let none = try level(ordinaryDays(3), at: 71)
        #expect(byHeartRate.allSatisfy { $0 <= none }, "A workout never leaves more than no workout")
    }

    /// Resting at or above max is bad input: the level stays in range and doesn't empty or fill because of it.
    @Test(arguments: badHeartRateRanges)
    func restingAtOrAboveMaxDoesNotPinTheLevel(_ resting: Double, max: Double) throws {
        let steps = ordinaryDays(3, resting: resting, max: max)
        #expect(steps.allSatisfy { (0...100).contains($0.level) })
        let evening = try level(steps, at: 48 + 8 + 16)
        #expect(evening > 5 && evening < 95, "evening level \(evening)")
    }

    /// Without a reserve heart rate can't be placed on it, so every step runs as one without a reading (#249).
    @Test(arguments: badHeartRateRanges)
    func restingAtOrAboveMaxRunsAsNoHeartRate(_ resting: Double, max: Double) {
        let heartRate = stride(from: 0.0, to: 3 * 3600, by: Resources.step).map {
            TimedValue(date: start.addingTimeInterval($0), value: 140)
        }
        let sleep = [night(.deep, from: 0, to: 60)], workouts = [DateInterval(start: minutes(90), duration: 3600)]
        let withReadings = run(minutes: 180, heartRate: heartRate, sleep: sleep, workouts: workouts, resting: resting, max: max)
        let without = run(minutes: 180, sleep: sleep, workouts: workouts, resting: resting, max: max)
        #expect(withReadings.map(\.level) == without.map(\.level))
        #expect(withReadings.map(\.cause) == without.map(\.cause))
    }

    // Sleep without stage detail

    @Test func unstagedChargeAppliesByPeriodStart() throws {
        let flat = try firstStep(bpm: nil, sleep: [night(nil)]).change
        #expect(abs(try firstStep(bpm: nil, sleep: [night(nil)], unstagedCharges: [start: 1.1]).change - 1.1) < 1e-12)
        let core = try firstStep(bpm: nil, sleep: [night(.core)]).change
        #expect(try firstStep(bpm: nil, sleep: [night(.core)], unstagedCharges: [start: 1.1]).change == core,
                "Staged sleep ignores it")
        #expect(try firstStep(bpm: nil, sleep: [night(nil, from: -30, to: 60)], unstagedCharges: [start: 1.1]).change == flat,
                "A period starting elsewhere charges the flat rate")
    }

    /// A night given as stage totals charges, per step, the time-weighted average of what each stage charges.
    @Test func sleepChargeIsTheAverageOfTheStages() throws {
        func stepCharge(_ stage: SleepStage?) throws -> Double { try firstStep(bpm: nil, sleep: [night(stage)]).change }
        let deep = try stepCharge(.deep), core = try stepCharge(.core), rem = try stepCharge(.rem)
        let awake = try stepCharge(.awake), unstaged = try stepCharge(nil)

        let allDeep = SleepNight(wakeDay: start, stages: [.deep: 3600], unspecified: 0)
        #expect(abs(Resources.sleepCharge(allDeep, over: allDeep.asleep) - deep) < 1e-12)
        #expect(Resources.sleepCharge(allDeep, over: 1800) <= deep + 1e-12, "Never more than the best stage")
        let allCore = SleepNight(wakeDay: start, stages: [.core: 3600], unspecified: 0)
        #expect(Resources.sleepCharge(allCore, over: 1800) <= deep + 1e-12)
        let onlyAwake = SleepNight(wakeDay: start, stages: [.awake: 3600], unspecified: 0)
        #expect(abs(Resources.sleepCharge(onlyAwake, over: 3600) - awake) < 1e-12)

        let mixed = SleepNight(wakeDay: start, stages: [.deep: 1800, .core: 3600, .rem: 1800, .awake: 1800], unspecified: 1800)
        let average = (1800 * deep + 3600 * core + 1800 * rem + 1800 * awake + 1800 * unstaged) / 9000
        #expect(abs(Resources.sleepCharge(mixed, over: 9000) - average) < 1e-12)
    }

    // Rating: WHOOP's bands, green from 67, yellow from 34

    @Test(arguments: ratingCases)
    func ratingBands(_ level: Int, rating: DayRating) {
        #expect(Resources.rating(level) == rating)
    }
}

// MARK: - Max heart rate

private let ageCases: [(Int, Double)] = [(30, 187), (40, 180), (0, 208), (100, 138)]

private let recordedCases: [(Double, Double)] = [(0, 187), (-5, 187), (150, 187), (187, 187), (187.5, 187.5), (195, 195),
                                                 (206.9, 206.9), (207, 207), (207.1, 207), (300, 207)]

struct MaxHeartRateEdgeTests {
    @Test func nothingKnownIsNil() {
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: nil) == nil)
    }

    /// Tanaka: 208 − 0.7 × age.
    @Test(arguments: ageCases)
    func ageOnly(_ age: Int, expected: Double) throws {
        #expect(abs(try #require(Resources.maxHeartRate(age: age, highestRecorded: nil)) - expected) < 1e-9)
    }

    @Test(arguments: [150.0, 220.0])
    func recordedOnlyIsReturnedAsIs(_ recorded: Double) {
        #expect(Resources.maxHeartRate(age: nil, highestRecorded: recorded) == recorded)
    }

    /// 0 or below is a source's "no reading", not a heart rate.
    @Test(arguments: [0.0, -5.0])
    func nonPositiveRecordedWithoutAgeIsNil(_ recorded: Double) {
        let result = Resources.maxHeartRate(age: nil, highestRecorded: recorded)
        #expect(result == nil, "\(String(describing: result))")
    }

    /// Age 30: formula 187, raised by a recorded value up to the +20 cap, 207.
    @Test(arguments: recordedCases)
    func recordedRaisesTheFormulaUpToTheCap(_ recorded: Double, expected: Double) throws {
        #expect(abs(try #require(Resources.maxHeartRate(age: 30, highestRecorded: recorded)) - expected) < 1e-9)
    }
}

// MARK: - Health Status and Recovery on one HRV reading (#278)

/// One source whose HRV was 60 ms for 30 nights and 56 ms last night, with a steady sleeping heart rate.
private struct SteadyHRVDipSource: HealthDataSource {
    let base = SampleDataSource()

    func daily(_ metric: QuantityMetric, days: Int) async throws -> [DayValue] { try await base.daily(metric, days: days) }
    func standHours(days: Int) async throws -> [DayValue] { try await base.standHours(days: days) }
    func overnight(days: Int) async throws -> [OvernightVitals] {
        let nights = try await base.overnight(days: days)
        return nights.enumerated().map { index, night in
            var night = night
            night.hrv = index == nights.count - 1 ? 56 : 60
            night.heartRate = 55
            return night
        }
    }
    func sleepNights(days: Int) async throws -> [SleepNight] { try await base.sleepNights(days: days) }
    func workouts(days: Int) async throws -> [WorkoutSummary] { try await base.workouts(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { try await base.heartRate(in: interval) }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { try await base.sleepPeriods(in: interval) }
    func age() async throws -> Int? { try await base.age() }
    func biologicalSex() async throws -> BiologicalSex? { try await base.biologicalSex() }
    func highestHeartRate(days: Int) async throws -> Double? { try await base.highestHeartRate(days: days) }
}

@MainActor
struct HRVExplanationTests {
    /// 56 ms is inside Health Status's 60 ± 6 ms range but under Recovery's 1 SD threshold (60 × e^−0.05 ≈ 57 ms).
    /// The calculations differ on purpose; the words say which check is which.
    @Test func inRangeHRVCanStillLowerRecovery() async throws {
        let builder = SnapshotBuilder(source: SteadyHRVDipSource())
        let health = try await builder.snapshot(for: .healthStatus)
        guard case .vitals(let vitals) = health.detail else { Issue.record("\(health.detail)"); return }
        #expect(try #require(vitals.first { $0.name == "HRV" }).state == .inRange)

        let recovery = try await builder.snapshot(for: .recovery)
        let reason = try #require(recovery.comparison)
        #expect(reason.hasPrefix("HRV below baseline"), "Not \"below normal\", which Health Status contradicts")
        let checks = try #require(try await builder.recoveryDays(1).last?.checks)
        let hrv = try #require(checks.first { $0.kind == .hrv })
        #expect(hrv.isOff && hrv.reason == "HRV below baseline")
        #expect(abs(hrv.limit - 60 * exp(-0.05)) < 0.01)

        // Each explanation names the other card's threshold, so the two cards don't read as the same check.
        #expect(CardKind.healthStatus.explanation.contains("can still lower Recovery"))
        #expect(CardKind.recovery.explanation.contains("can be in range there and still count as off here"))
    }
}

// MARK: - More factors (#287)

struct MoreFactorsTests {
    /// The count says it's more factors, in each language's plural, never a bare "+2" that reads like a score change.
    @Test func countNamesTheFactors() throws {
        #expect(Recovery.moreFactors(1) == "1 more factor")
        #expect(Recovery.moreFactors(3) == "3 more factors")
        let russian = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:)))
        let ru = { (count: Int) in
            String(localized: "\(count) more factors", bundle: russian, locale: Locale(identifier: "ru"))
        }
        #expect(ru(1) == "ещё 1 фактор")
        #expect(ru(3) == "ещё 3 фактора")
        #expect(ru(5) == "ещё 5 факторов")
    }

    /// No flagged input says it's close to normal; one names it alone; several name the first and count the rest.
    @Test func zeroOneAndSeveralFlaggedInputs() throws {
        let steady = Array(repeating: 60.0, count: 30)
        func status(asleep: TimeInterval, breathing: Double) throws -> Recovery.Result {
            try #require(Recovery.status(Recovery.Input(hrv: 60, hrvHistory: steady, restingHeartRate: 55,
                                                        restingHeartRateHistory: Array(repeating: 55, count: 30),
                                                        asleep: asleep, respiratoryRate: breathing,
                                                        respiratoryRateHistory: Array(repeating: 14, count: 30))))
        }
        #expect(try status(asleep: 8 * 3600, breathing: 14).reason == "Close to your normal")
        #expect(try status(asleep: 6 * 3600, breathing: 14).reason == "Short sleep")
        let both = try status(asleep: 6 * 3600, breathing: 18)
        #expect(both.reason == "Short sleep · 1 more factor")
        #expect(both.rating == .poor, "The rating is unchanged")
    }
}
