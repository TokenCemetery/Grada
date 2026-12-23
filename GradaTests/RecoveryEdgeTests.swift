import Foundation
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain

// Edge cases for Recovery (#244); the other recovery calculators' are in the GradaDomain package.
// Each test states how the calculator should behave; where the code differs, the expectation is a known issue.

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
