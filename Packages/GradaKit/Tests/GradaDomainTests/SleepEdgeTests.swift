import Foundation
import Testing
@testable import GradaDomain

private let hour: TimeInterval = 3600

struct SleepNeedEdgeTests {
    @Test(arguments: [(nil, 9.0), (0, 9), (64, 9), (65, 8), (90, 8)] as [(Int?, Double)])
    func rangeFollowsTheNSFByAge(age: Int?, topHours: Double) {
        #expect(SleepNeed.range(age: age) == 7 * hour...topHours * hour)
    }

    @Test func personalNeedsFourFreeNights() {
        #expect(SleepNeed.personal(freeNights: [], age: 30) == SleepNeed.baseline, "No free nights")
        #expect(SleepNeed.personal(freeNights: [], age: 30, fallback: 8.5 * hour) == 8.5 * hour)
        #expect(SleepNeed.personal(freeNights: [8, 8, 8].map { $0 * hour }, age: 30) == SleepNeed.baseline)
        #expect(SleepNeed.personal(freeNights: [8, 8, 8].map { $0 * hour }, age: 30, fallback: 7.5 * hour) == 7.5 * hour)
        #expect(SleepNeed.personal(freeNights: [8, 8, 8, 8].map { $0 * hour }, age: 30, fallback: 7.5 * hour) == 8 * hour,
                "Four nights replace the fallback")
    }

    @Test func personalIsTheMedianOfFreeNights() {
        // Even count: (8 + 8.5) / 2 = 8.25 h. Unsorted on purpose.
        #expect(SleepNeed.personal(freeNights: [9, 7, 8.5, 8].map { $0 * hour }, age: 30) == 8.25 * hour)
        // Odd count: the middle of 7, 7.5, 8, 8.5, 9 is 8 h.
        #expect(SleepNeed.personal(freeNights: [9, 7.5, 8, 7, 8.5].map { $0 * hour }, age: 30) == 8 * hour)
        // One very long night doesn't move a median.
        #expect(SleepNeed.personal(freeNights: [7.5, 7.5, 7.5, 7.5, 14].map { $0 * hour }, age: 30) == 7.5 * hour)
    }

    @Test(arguments: [(5.0, nil, 7.0), (5, 70, 7), (10, nil, 9), (10, 64, 9), (10, 65, 8), (8.5, 65, 8), (9, 30, 9)] as [(Double, Int?, Double)])
    func personalStaysInTheNSFRange(medianHours: Double, age: Int?, needHours: Double) {
        let nights = Array(repeating: medianHours * hour, count: 4)
        #expect(SleepNeed.personal(freeNights: nights, age: age) == needHours * hour)
    }

    /// Payback never takes the night past the top of the NSF range, and never exceeds an hour.
    @Test(arguments: [
        (10 * 3600.0, 7.0, 30 as Int?, 3600.0),  // At most an hour a night.
        (2 * 3600, 9, 30, 0),                    // A need at the top of the range leaves no room.
        (2 * 3600, 9.5, 30, 0),                  // Above the range: 0, not −30 minutes.
        (2 * 3600, 9.5, nil, 0),
        (2 * 3600, 7.5, 65, 1800),               // 8 h − 7.5 h = 30 minutes of room from 65.
        (2 * 3600, 7.5, 64, 3600),               // 9 h − 7.5 h = 90 minutes of room, capped at an hour.
        (0, 7, 30, 0),                           // No debt, nothing to pay back.
    ] as [(Double, Double, Int?, Double)])
    func paybackLimits(debt: Double, needHours: Double, age: Int?, payback: Double) {
        #expect(SleepNeed.payback(debt: debt, need: needHours * hour, age: age) == payback)
    }

    /// Random debts, needs (goals may sit outside the range) and ages, fixed seed.
    @Test func paybackStaysWithinItsLimits() {
        var random = SplitMix64(seed: 2441)
        let ages: [Int?] = [nil, 18, 40, 64, 65, 90]
        for _ in 0..<2000 {
            let debt = Double(Int.random(in: 0...(20 * 3600), using: &random))
            let need = Double(Int.random(in: (5 * 3600)...(10 * 3600), using: &random))
            let age = ages.randomElement(using: &random)!
            let payback = SleepNeed.payback(debt: debt, need: need, age: age)
            let top = SleepNeed.range(age: age).upperBound
            #expect(payback >= 0 && payback <= debt && payback <= 3600, "debt \(debt), need \(need), age \(String(describing: age))")
            #expect(payback == 0 || need + payback <= top, "debt \(debt), need \(need), age \(String(describing: age))")
        }
    }

    /// Once learned from enough free nights, the need is always inside the NSF range for the age.
    @Test func learnedNeedIsAlwaysInTheRange() {
        var random = SplitMix64(seed: 2442)
        let ages: [Int?] = [nil, 18, 40, 64, 65, 90]
        for _ in 0..<1000 {
            let nights = (0..<Int.random(in: SleepNeed.minimumFreeNights...10, using: &random)).map { _ in
                Double(Int.random(in: (2 * 3600)...(14 * 3600), using: &random))
            }
            let age = ages.randomElement(using: &random)!
            #expect(SleepNeed.range(age: age).contains(SleepNeed.personal(freeNights: nights, age: age)), "\(nights)")
        }
    }

    /// Debt is never negative, and a night without data adds none.
    @Test func debtIsNeverNegative() {
        var random = SplitMix64(seed: 2443)
        for _ in 0..<300 {
            let count = Int.random(in: 1...30, using: &random)
            let asleep: [TimeInterval?] = (0..<count).map { _ in
                Bool.random(using: &random) ? nil : Double(Int.random(in: 0...(12 * 3600), using: &random))
            }
            let need = (0..<count).map { _ in Double(Int.random(in: (7 * 3600)...(9 * 3600), using: &random)) }
            let debt = SleepNeed.debt(shortfalls: SleepNeed.shortfalls(asleep: asleep, need: need))
            #expect(debt.allSatisfy { $0 >= 0 })
            for index in debt.indices.dropFirst() where asleep[index] == nil {
                #expect(debt[index] <= debt[index - 1], "A night without data never adds debt")
            }
        }
    }

    @Test func shortfallsSkipMissingAndLongNights() {
        #expect(SleepNeed.shortfalls(asleep: [nil, 9 * hour, 7 * hour, 6.5 * hour], need: Array(repeating: 7 * hour, count: 4))
                == [0, 0, 0, 1800])
        #expect(SleepNeed.shortfalls(asleep: [], need: []) == [])
    }

    @Test func shortfallsStopAtTheShorterArray() {
        #expect(SleepNeed.shortfalls(asleep: [6 * hour, 6 * hour, 6 * hour], need: [7 * hour, 7 * hour]) == [3600, 3600])
        #expect(SleepNeed.shortfalls(asleep: [6 * hour], need: [7 * hour, 7 * hour, 7 * hour]) == [3600])
    }

    @Test func debtOfEmptyIsEmpty() {
        #expect(SleepNeed.debt(shortfalls: []) == [])
    }

    /// 15 nights each 10 minutes short: debt grows 600 a night, then holds at 14 × 600 = 8400 once the window is full.
    @Test func debtStopsGrowingAtFourteenNights() {
        let debt = SleepNeed.debt(shortfalls: Array(repeating: 600, count: 15))
        #expect(debt.count == 15)
        #expect(debt[0] == 600, "The first night's debt is its own shortfall")
        #expect(debt[12] == 13 * 600)
        #expect(debt[13] == 14 * 600)
        #expect(debt[14] == 14 * 600)
    }

    /// A 10-hour night between two 6-hour ones against a 7-hour need: shortfalls 3600, 0, 3600.
    @Test func longNightDoesNotReduceDebt() {
        let shortfalls = SleepNeed.shortfalls(asleep: [6 * hour, 10 * hour, 6 * hour], need: Array(repeating: 7 * hour, count: 3))
        #expect(SleepNeed.debt(shortfalls: shortfalls) == [3600, 3600, 7200])
    }

    @Test(arguments: [
        ([], nil),
        ([5], 5),
        ([3, 1, 2], 2),
        ([10, 40, 20, 30], 25),
        ([9, 1, 5, 7, 3], 5),
        ([2, 2, 2, 9], 2),
        ([1, 9, 9], 9),
        ([4, 4], 4),
        // Bedtime offsets before midnight are negative.
        ([-3600, 0, -1800], -1800),
    ] as [([Double], Double?)])
    func bedtimeMedian(values: [Double], median: Double?) {
        #expect(Bedtime.median(values) == median)
    }

    /// The true median in any order: at most half the values lie on either side of it, and shuffling changes nothing.
    @Test func bedtimeMedianIgnoresOrder() throws {
        var random = SplitMix64(seed: 2444)
        for _ in 0..<500 {
            let values = (0..<Int.random(in: 1...15, using: &random)).map { _ in Double(Int.random(in: -20...20, using: &random)) * 900 }
            let median = try #require(Bedtime.median(values))
            #expect(Bedtime.median(values.shuffled(using: &random)) == median)
            #expect(values.filter { $0 < median }.count <= values.count / 2, "\(values)")
            #expect(values.filter { $0 > median }.count <= values.count / 2, "\(values)")
        }
    }
}

struct SleepConsistencyEdgeTests {
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
    private let day: TimeInterval = 24 * 3600

    /// Sleep in block `block` from `from` to `to` hours after the block starts.
    private func sleep(_ block: Int, _ from: Double, _ to: Double, _ stage: SleepStage? = .core) -> SleepPeriod {
        SleepPeriod(start: start.addingTimeInterval(Double(block) * day + from * hour),
                    end: start.addingTimeInterval(Double(block) * day + to * hour), stage: stage)
    }

    /// The same 8 hours in each listed block, except `shifted`, which runs 2 hours later.
    private func nights(_ blocks: some Sequence<Int> = 0..<7, shifted: Int? = nil) -> [SleepPeriod] {
        blocks.map { $0 == shifted ? sleep($0, 13, 21) : sleep($0, 11, 19) }
    }

    @Test func fiveMeasuredBlocksAreEnough() throws {
        #expect(SleepConsistency.index(sleep: nights(0..<4), start: start) == nil)
        #expect(try #require(SleepConsistency.index(sleep: nights(0..<5), start: start)) == 100)
        // Five scattered blocks still have adjacent pairs: (4, 5) and (5, 6).
        #expect(try #require(SleepConsistency.index(sleep: nights([0, 2, 4, 5, 6]), start: start)) == 100)
    }

    /// Phillips et al.: 200 × P − 100 over 6 block pairs of 1440 minutes (8640 pairs). A night 2 hours late differs
    /// from each neighbour in 2 × 120 = 240 minutes.
    @Test(arguments: [(0, 8400.0), (1, 8160), (3, 8160), (5, 8160), (6, 8400)])
    func oneShiftedNight(shifted: Int, same: Double) throws {
        let index = try #require(SleepConsistency.index(sleep: nights(shifted: shifted), start: start))
        #expect(index == 200 * same / 8640 - 100)
    }

    /// Blocks 0–2 at 11–19, block 3 missing, blocks 4–6 at 13–21: the only pairs that differ touch block 3.
    @Test func missingBlockSkipsBothItsPairs() throws {
        let sleep = (0..<3).map { self.sleep($0, 11, 19) } + (4..<7).map { self.sleep($0, 13, 21) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start)) == 100)
    }

    @Test func untilLeavesLaterMinutesOut() throws {
        let sleep = nights(shifted: 3)
        // Pairs (0,1) and (1,2) only: block 3's shift isn't seen.
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start, until: start + 3 * day)) == 100)
        // Adds pair (2,3): 240 of 4320 differ.
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start, until: start + 4 * day)) == 200 * 4080.0 / 4320 - 100)
        // Half of pair (2,3): minutes 0–2159; block 2 sleeps 11:00–12:00 and block 3 doesn't, 60 of 2160... plus 1440
        // from pairs (0,1), (1,2): 60 of 3600 differ.
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start, until: start + 3.5 * day)) == 200 * 3540.0 / 3600 - 100)
        #expect(SleepConsistency.index(sleep: sleep, start: start, until: start + day) == nil, "No pairs")
        #expect(SleepConsistency.index(sleep: sleep, start: start, until: start) == nil)
        #expect(SleepConsistency.index(sleep: sleep, start: start, until: start - day) == nil)
        let all = 200 * 8160.0 / 8640 - 100
        #expect(SleepConsistency.index(sleep: sleep, start: start) == all, "The default leaves nothing out")
        #expect(SleepConsistency.index(sleep: sleep, start: start, until: start + 30 * day) == all)
    }

    @Test func awakePeriodsAreNotARecord() {
        let sleep = nights(0..<4) + [sleep(4, 11, 19, .awake)]
        #expect(SleepConsistency.index(sleep: sleep, start: start) == nil)
    }

    /// An awake period where every block is awake changes nothing.
    @Test func awakePeriodsAreNotAsleep() throws {
        let sleep = nights() + [sleep(3, 2, 6, .awake)]
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start)) == 100)
    }

    /// Unstaged sleep (`stage == nil`) is sleep for the index.
    @Test func unstagedSleepCounts() throws {
        let sleep = (0..<5).map { self.sleep($0, 11, 19, nil) }
        #expect(try #require(SleepConsistency.index(sleep: sleep, start: start)) == 100)
    }

    /// Nights from 20:00 to 04:00 (hours 20–28 of each block). Block 6's night runs past the week; a night from
    /// before `start` fills block 0's first 4 hours. Clipped, every block sleeps 0–4 and 20–24.
    @Test func periodsAreClippedToTheWeek() throws {
        let crossing = (0..<7).map { sleep($0, 20, 28) }
        let early = sleep(0, -4, 4)
        #expect(try #require(SleepConsistency.index(sleep: crossing + [early], start: start)) == 100)
        // Without it, block 0's first 4 hours are awake against block 1's asleep: 240 of 8640 differ.
        #expect(try #require(SleepConsistency.index(sleep: crossing, start: start)) == 200 * 8400.0 / 8640 - 100)
        // Periods wholly outside the week change nothing.
        let outside = [sleep(-3, 0, 8), sleep(8, 0, 8), sleep(0, -6, 0)]
        #expect(try #require(SleepConsistency.index(sleep: crossing + [early] + outside, start: start)) == 100)
    }

    @Test func periodsOutsideTheWeekAreNotARecord() {
        let outside = [sleep(-3, 0, 8), sleep(7, 0, 8), sleep(9, 0, 8), sleep(0, -6, 0)]
        #expect(SleepConsistency.index(sleep: nights(0..<4) + outside, start: start) == nil)
    }

    @Test func emptyAndReversedPeriodsAreIgnored() {
        let zero = SleepPeriod(start: start + 4 * day + 3 * hour, end: start + 4 * day + 3 * hour, stage: .core)
        let reversed = SleepPeriod(start: start + 4 * day + 8 * hour, end: start + 4 * day + 3 * hour, stage: .core)
        #expect(SleepConsistency.index(sleep: nights(0..<4) + [zero], start: start) == nil)
        #expect(SleepConsistency.index(sleep: nights(0..<4) + [reversed], start: start) == nil)
        #expect(SleepConsistency.index(sleep: [zero, reversed], start: start) == nil)
    }

    @Test func crossingABoundaryMarksBothBlocks() {
        // Blocks 0–2, then 3 and 4 from one period that runs from block 3's 20:00 to block 4's 02:00.
        #expect(SleepConsistency.index(sleep: nights(0..<3) + [sleep(3, 20, 26)], start: start) != nil)
        // Ending exactly on the boundary marks block 3 only; starting exactly on it marks block 4 only.
        #expect(SleepConsistency.index(sleep: nights(0..<3) + [sleep(3, 20, 24)], start: start) == nil)
        #expect(SleepConsistency.index(sleep: nights(0..<3) + [sleep(4, 0, 2)], start: start) == nil)
    }

    /// A 30-second record in block 4 is a record: the block counts as measured. Block 4 is otherwise awake against
    /// block 3's 8 hours, so the index is well below 100 but inside its scale.
    @Test func periodShorterThanAMinute() throws {
        let blip = SleepPeriod(start: start + 4 * day + 12 * hour + 10, end: start + 4 * day + 12 * hour + 40, stage: .core)
        let index = try #require(SleepConsistency.index(sleep: nights(0..<4) + [blip], start: start))
        #expect(index > -100 && index < 100)
    }

    /// A night given in pieces split at the block boundary (or at any second) scores the same as one period.
    @Test func splitNightScoresLikeOnePeriod() throws {
        let whole = (0..<7).map { sleep($0, 20, 28) }
        let atBoundary = (0..<7).flatMap { [sleep($0, 20, 24), sleep($0, 24, 28)] }
        let offMinute = (0..<7).flatMap { [sleep($0, 20, 23.99), sleep($0, 23.99, 28)] }
        let expected = try #require(SleepConsistency.index(sleep: whole, start: start))
        #expect(SleepConsistency.index(sleep: atBoundary, start: start) == expected)
        #expect(SleepConsistency.index(sleep: offMinute, start: start) == expected)
    }

    /// Random weeks (fixed seed): the index stays in −100…100, and order, duplicates, awake periods and splitting a
    /// period at any second don't change it.
    @Test func randomWeeksKeepTheirInvariants() {
        var random = SplitMix64(seed: 2445)
        let stages: [SleepStage?] = [.core, .deep, .rem, nil, .awake]
        for _ in 0..<150 {
            let sleep = (0..<7).flatMap { block -> [SleepPeriod] in
                (0..<Int.random(in: 0...3, using: &random)).map { _ in
                    let from = Double(Int.random(in: -7200...(30 * 3600), using: &random))
                    let length = Double(Int.random(in: 1...(10 * 3600), using: &random))
                    return SleepPeriod(start: start + Double(block) * day + from, end: start + Double(block) * day + from + length,
                                       stage: stages.randomElement(using: &random)!)
                }
            }
            let index = SleepConsistency.index(sleep: sleep, start: start)
            if let index { #expect(index >= -100 && index <= 100) }
            #expect(SleepConsistency.index(sleep: sleep.shuffled(using: &random), start: start) == index, "Order")
            #expect(SleepConsistency.index(sleep: sleep + sleep, start: start) == index, "Duplicates")
            #expect(SleepConsistency.index(sleep: sleep.filter { $0.stage != .awake }, start: start) == index, "Awake periods")
            let split = sleep.flatMap { period -> [SleepPeriod] in
                let cut = period.start + Double(Int.random(in: 0...Int(period.end.timeIntervalSince(period.start)), using: &random))
                return [SleepPeriod(start: period.start, end: cut, stage: period.stage),
                        SleepPeriod(start: cut, end: period.end, stage: period.stage)]
            }
            #expect(SleepConsistency.index(sleep: split, start: start) == index, "Split periods")
        }
    }

    @Test(arguments: [0, 1, 2, 4])
    func tooFewDaysGiveNothing(days: Int) {
        #expect(SleepConsistency.index(sleep: nights() + [sleep(-1, 20, 30)], start: start, days: days) == nil)
    }

    @Test func fiveDayWindowIsEnough() throws {
        #expect(try #require(SleepConsistency.index(sleep: nights(), start: start, days: 5)) == 100)
    }

    /// Each night split into overlapping pieces and duplicated scores like the plain nights.
    @Test func overlapsAndDuplicatesCountOnce() throws {
        let split = (0..<7).flatMap { block -> [SleepPeriod] in
            let (from, to): (Double, Double) = block == 3 ? (13, 21) : (11, 19)
            return [sleep(block, from, from + 5), sleep(block, from + 3, to), sleep(block, from, to), sleep(block, from, to)]
        }
        #expect(try #require(SleepConsistency.index(sleep: split, start: start)) == 200 * 8160.0 / 8640 - 100)
    }

    @Test(arguments: [(100.0, DayRating.good), (81.0, .good), (80.99, .fair), (73.8, .fair), (73.79, .poor), (0, .poor), (-100, .poor)])
    func rating(index: Double, rating: DayRating) {
        #expect(SleepConsistency.rating(index) == rating)
    }
}

/// A small deterministic generator (SplitMix64), so random cases repeat run to run.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
