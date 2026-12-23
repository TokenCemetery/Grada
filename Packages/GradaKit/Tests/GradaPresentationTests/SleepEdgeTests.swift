import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

private let hour: TimeInterval = 3600

struct SleepScoreEdgeTests {
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)

    /// A period from `from` to `to` seconds after `start`.
    private func period(_ from: TimeInterval, _ to: TimeInterval, _ stage: SleepStage?) -> SleepPeriod {
        SleepPeriod(start: start + from, end: start + to, stage: stage)
    }

    private func minutes(_ from: Double, _ to: Double, _ stage: SleepStage?) -> SleepPeriod {
        period(from * 60, to * 60, stage)
    }

    private func quality(asleep: TimeInterval = 8 * hour, wake: TimeInterval = 600, awakenings: Int? = 0) -> SleepScore.Quality {
        SleepScore.Quality(asleep: asleep, wakeAfterOnset: wake, longAwakenings: awakenings)
    }

    // MARK: quality(periods)

    @Test(arguments: [
        [],
        [(0.0, 480.0, nil)],
        [(0, 240, nil), (240, 480, nil)],
        [(0, 30, SleepStage.awake), (30, 60, .awake)],
        [(0, 30, .awake), (30, 480, nil)],
    ] as [[(Double, Double, SleepStage?)]])
    func noQualityWithoutSleepStages(night: [(Double, Double, SleepStage?)]) {
        #expect(SleepScore.quality(night.map { minutes($0.0, $0.1, $0.2) }) == nil)
    }

    @Test func backToBackStagesHaveNoTimeAwake() throws {
        let quality = try #require(SleepScore.quality([minutes(0, 120, .core), minutes(120, 240, .deep), minutes(240, 480, .rem)]))
        #expect(quality == SleepScore.Quality(asleep: 480 * 60, wakeAfterOnset: 0, longAwakenings: 0))
    }

    /// An awakening must be longer than 5 minutes.
    @Test(arguments: [(300.0, 0), (301, 1), (299, 0)])
    func fiveMinuteGap(gap: TimeInterval, awakenings: Int) throws {
        let quality = try #require(SleepScore.quality([period(0, 6000, .core), period(6000 + gap, 12000 + gap, .core)]))
        #expect(quality == SleepScore.Quality(asleep: 12000, wakeAfterOnset: gap, longAwakenings: awakenings))
    }

    @Test func awakePeriodCountsLikeAGap() throws {
        let gap = try #require(SleepScore.quality([minutes(0, 100, .core), minutes(110, 200, .deep)]))
        let awake = try #require(SleepScore.quality([minutes(0, 100, .core), minutes(100, 110, .awake), minutes(110, 200, .deep)]))
        #expect(awake == gap)
        #expect(gap == SleepScore.Quality(asleep: 190 * 60, wakeAfterOnset: 600, longAwakenings: 1))
        // Lying awake before falling asleep and after the final wake-up isn't WASO.
        let edges = try #require(SleepScore.quality([minutes(-30, 0, .awake), minutes(0, 100, .core), minutes(100, 110, .awake),
                                                     minutes(110, 200, .deep), minutes(200, 260, .awake)]))
        #expect(edges == gap)
    }

    @Test(arguments: [
        // Overlapping: 0–300 and 200–480 are one stretch of 480 minutes.
        ([(0.0, 300.0, SleepStage.core), (200, 480, .deep)], 480.0, 0.0, 0),
        // Nested.
        ([(0, 480, .core), (60, 120, .deep)], 480, 0, 0),
        // Duplicate.
        ([(0, 240, .core), (0, 240, .core), (240, 480, .rem)], 480, 0, 0),
        // Unsorted: 0–250 and 300–480, with 50 minutes awake between.
        ([(300, 480, .rem), (0, 200, .core), (200, 250, .deep)], 430, 50, 1),
        // A nested period ends before the one holding it; the gap after is measured from the outer end: 480–500.
        ([(0, 480, .core), (60, 120, .deep), (500, 560, .rem)], 540, 20, 1),
        // Same start, the shorter one first.
        ([(0, 60, .deep), (0, 300, .core), (310, 400, .rem)], 390, 10, 1),
    ] as [([(Double, Double, SleepStage?)], Double, Double, Int)])
    func overlappingPeriodsCountOnce(night: [(Double, Double, SleepStage?)], asleep: Double, wake: Double, awakenings: Int) throws {
        let quality = try #require(SleepScore.quality(night.map { minutes($0.0, $0.1, $0.2) }))
        #expect(quality == SleepScore.Quality(asleep: asleep * 60, wakeAfterOnset: wake * 60, longAwakenings: awakenings))
    }

    /// A night split at midnight scores the same as the same sleep given as one period.
    @Test func nightSplitAtMidnightIsOneNight() throws {
        let whole = try #require(SleepScore.quality([minutes(0, 200, .core), minutes(210, 480, .core)]))
        let split = try #require(SleepScore.quality([minutes(0, 200, .core), minutes(210, 300, .core), minutes(300, 480, .core)]))
        let offSecond = try #require(SleepScore.quality([minutes(0, 200, .core), period(210 * 60, 300 * 60 + 17, .core),
                                                         period(300 * 60 + 17, 480 * 60, .core)]))
        #expect(split == whole)
        #expect(offSecond == whole)
    }

    /// Random nights of minute-aligned staged and awake periods (fixed seed): asleep is the union of the sleep
    /// stages, time awake is never negative, and asleep plus time awake spans first sleep to last.
    @Test func randomNightsKeepTheirInvariants() throws {
        var random = SplitMix64(seed: 244)
        let stages: [SleepStage?] = [.core, .deep, .rem, .awake]
        for _ in 0..<300 {
            let night = (0..<Int.random(in: 1...8, using: &random)).map { _ in
                let from = Double(Int.random(in: 0..<600, using: &random))
                return minutes(from, from + Double(Int.random(in: 1...120, using: &random)), stages.randomElement(using: &random)!)
            }
            let staged = night.filter { $0.stage != nil && $0.stage != .awake }
            guard let quality = SleepScore.quality(night) else {
                #expect(staged.isEmpty)
                continue
            }
            var minute = Set<Int>()
            for period in staged {
                minute.formUnion(Int(period.start.timeIntervalSince(start) / 60)..<Int(period.end.timeIntervalSince(start) / 60))
            }
            let span = try #require(staged.map(\.end).max()).timeIntervalSince(try #require(staged.map(\.start).min()))
            #expect(quality.asleep == Double(minute.count) * 60)
            #expect(quality.wakeAfterOnset >= 0)
            #expect(quality.asleep + quality.wakeAfterOnset == span)
            #expect(try #require(quality.longAwakenings) >= 0)
        }
    }

    /// A staged night with an unstaged stretch in the middle, as a source that writes "asleep, unspecified" when it
    /// can't tell the stage would record. That stretch is recorded sleep, not time awake.
    @Test func unstagedStretchInAStagedNight() throws {
        let quality = try #require(SleepScore.quality([minutes(0, 120, .core), minutes(120, 360, nil), minutes(360, 480, .rem)]))
        #expect(quality.wakeAfterOnset == 0)
        #expect(quality.longAwakenings == 0)
        #expect(quality.asleep == 480 * 60)
        // An unstaged period overlapping staged ones changes nothing.
        let overlapped = try #require(SleepScore.quality([minutes(0, 240, .core), minutes(0, 480, nil), minutes(240, 480, .rem)]))
        #expect(overlapped == SleepScore.Quality(asleep: 480 * 60, wakeAfterOnset: 0, longAwakenings: 0))
        // A gap between unstaged and staged sleep is time awake, as between staged periods.
        let apart = try #require(SleepScore.quality([minutes(0, 30, nil), minutes(60, 480, .core)]))
        #expect(apart == SleepScore.Quality(asleep: 450 * 60, wakeAfterOnset: 30 * 60, longAwakenings: 1))
    }

    // MARK: quality(night)

    @Test func stageTotalsWithoutSleepGiveNoQuality() {
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800], unspecified: 0)) == nil)
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800, .deep: 0, .core: 0, .rem: 0], unspecified: 0)) == nil)
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800], unspecified: 7 * hour)) == nil)
    }

    @Test func stageTotalsAreAsleepAndAwake() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: hour, .core: 4 * hour, .rem: 1.5 * hour, .awake: 900], unspecified: 0)
        #expect(SleepScore.quality(night) == SleepScore.Quality(asleep: 6.5 * hour, wakeAfterOnset: 900, longAwakenings: nil))
        let coreOnly = SleepNight(wakeDay: start, stages: [.core: 6 * hour], unspecified: 0)
        #expect(SleepScore.quality(coreOnly) == SleepScore.Quality(asleep: 6 * hour, wakeAfterOnset: 0, longAwakenings: nil))
    }

    /// Asleep time is all of the night's sleep, unspecified included, and matches the night's own asleep total.
    @Test func stageTotalsCountUnspecifiedSleep() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: hour, .core: 3 * hour, .awake: 600], unspecified: 3 * hour)
        let quality = try #require(SleepScore.quality(night))
        #expect(quality.asleep == night.asleep)
        #expect(quality.asleep == 7 * hour)
        #expect(quality.wakeAfterOnset == 600)
    }

    // MARK: score

    @Test func noScoreWithoutQualityOrRegularity() {
        #expect(SleepScore.score(quality: nil, need: 7 * hour, regularity: nil, age: nil) == nil)
        #expect(SleepScore.score(quality: quality(), need: 7 * hour, regularity: nil, age: nil) == nil)
        #expect(SleepScore.score(quality: nil, need: 7 * hour, regularity: 100, age: nil) == nil)
    }

    /// Four indicators with an awakening count: each met adds 25.
    @Test(arguments: [
        (8 * 3600.0, 600.0, 0, 85.0, 100, DayRating.good),
        (6 * 3600, 600, 0, 85, 75, .fair),
        (6 * 3600, 3600, 0, 85, 50, .poor),
        (6 * 3600, 3600, 3, 85, 25, .poor),
        (6 * 3600, 3600, 3, 70, 0, .poor),
    ] as [(Double, Double, Int, Double, Int, DayRating)])
    func fourIndicators(asleep: Double, wake: Double, awakenings: Int, regularity: Double, score: Int, rating: DayRating) throws {
        let result = try #require(SleepScore.score(quality: quality(asleep: asleep, wake: wake, awakenings: awakenings),
                                                   need: 7 * hour, regularity: regularity, age: 30))
        #expect(result.score == score)
        #expect(result.rating == rating)
    }

    /// Three indicators from stage totals: 100 × 2/3 rounds to 67, 100 × 1/3 to 33.
    @Test(arguments: [
        (8 * 3600.0, 600.0, 85.0, 100, DayRating.good),
        (6 * 3600, 600, 85, 67, .fair),
        (6 * 3600, 3600, 85, 33, .poor),
        (6 * 3600, 3600, 70, 0, .poor),
    ] as [(Double, Double, Double, Int, DayRating)])
    func threeIndicators(asleep: Double, wake: Double, regularity: Double, score: Int, rating: DayRating) throws {
        let result = try #require(SleepScore.score(quality: quality(asleep: asleep, wake: wake, awakenings: nil),
                                                   need: 7 * hour, regularity: regularity, age: 30))
        #expect(result.score == score)
        #expect(result.rating == rating)
    }

    /// Each cut-off on both sides; the other indicators are met, so a miss scores 75.
    @Test(arguments: [
        (7 * 3600.0, 600.0, 0, 85.0, 30 as Int?, true),   // Asleep equal to the need.
        (7 * 3600 - 1, 600, 0, 85, 30, false),
        (8 * 3600, 1200, 0, 85, 30, true),                 // 20 minutes awake.
        (8 * 3600, 1201, 0, 85, 30, false),
        (8 * 3600, 1200, 0, 85, 64, true),
        (8 * 3600, 1201, 0, 85, 64, false),
        (8 * 3600, 1200, 0, 85, nil, true),
        (8 * 3600, 1201, 0, 85, nil, false),
        (8 * 3600, 1800, 0, 85, 65, true),                 // 30 minutes from 65.
        (8 * 3600, 1801, 0, 85, 65, false),
        (8 * 3600, 600, 1, 85, 30, true),                  // One long awakening.
        (8 * 3600, 600, 2, 85, 30, false),
        (8 * 3600, 600, 1, 85, nil, true),
        (8 * 3600, 600, 2, 85, 64, false),
        (8 * 3600, 600, 2, 85, 65, true),                  // Two from 65.
        (8 * 3600, 600, 3, 85, 65, false),
        (8 * 3600, 600, 0, 73.8, 30, true),                // Regularity at the lower quartile.
        (8 * 3600, 600, 0, 73.79, 30, false),
    ] as [(Double, Double, Int, Double, Int?, Bool)])
    func cutOffs(asleep: Double, wake: Double, awakenings: Int, regularity: Double, age: Int?, met: Bool) throws {
        let result = try #require(SleepScore.score(quality: quality(asleep: asleep, wake: wake, awakenings: awakenings),
                                                   need: 7 * hour, regularity: regularity, age: age))
        #expect(result.score == (met ? 100 : 75))
    }

    @Test(arguments: [
        (8 * 3600.0, 600.0, 0 as Int?, 85.0, [], "All indicators met"),
        (6 * 3600, 600, 0, 85, [.duration], "Short sleep"),
        (8 * 3600, 3600, 0, 85, [.timeAwake], "Long time awake"),
        (8 * 3600, 600, 3, 85, [.awakenings], "Woke up often"),
        (8 * 3600, 600, 0, 70, [.regularity], "Irregular schedule"),
        (6 * 3600, 3600, 0, 85, [.duration, .timeAwake], "Short sleep · 1 more"),
        (6 * 3600, 600, 0, 70, [.duration, .regularity], "Short sleep · 1 more"),
        (8 * 3600, 3600, 3, 70, [.timeAwake, .awakenings, .regularity], "Long time awake · 2 more"),
        (8 * 3600, 600, 3, 70, [.awakenings, .regularity], "Woke up often · 1 more"),
        (6 * 3600, 3600, 3, 70, [.duration, .timeAwake, .awakenings, .regularity], "Short sleep · 3 more"),
        (8 * 3600, 3600, nil, 70, [.timeAwake, .regularity], "Long time awake · 1 more"),
        (8 * 3600, 600, nil, 70, [.regularity], "Irregular schedule"),
    ] as [(Double, Double, Int?, Double, [SleepScore.Indicator], String)])
    func reasonNamesTheFirstMiss(asleep: Double, wake: Double, awakenings: Int?, regularity: Double,
                                  missed: [SleepScore.Indicator], reason: String) throws {
        let result = try #require(SleepScore.score(quality: quality(asleep: asleep, wake: wake, awakenings: awakenings),
                                                   need: 7 * hour, regularity: regularity, age: 30))
        #expect(result.missed == missed)
        #expect(result.reason == reason)
    }

    /// Every combination of indicators met, with and without an awakening count: the score stays in 0…100, meeting
    /// one more indicator never lowers it, 100 is Good, and a higher score never gets a worse rating.
    @Test func scoreAndRatingAgree() throws {
        let rank: [DayRating: Int] = [.poor: 0, .fair: 1, .good: 2]
        var results: [SleepScore.Result] = []
        for counted in [true, false] {
            for mask in 0..<16 where counted || mask & 4 == 0 {
                func result(_ mask: Int) throws -> SleepScore.Result {
                    try #require(SleepScore.score(
                        quality: quality(asleep: mask & 1 != 0 ? 8 * hour : 6 * hour, wake: mask & 2 != 0 ? 600 : 3600,
                                         awakenings: counted ? (mask & 4 != 0 ? 0 : 3) : nil),
                        need: 7 * hour, regularity: mask & 8 != 0 ? 85 : 70, age: 30))
                }
                let current = try result(mask)
                results.append(current)
                #expect((0...100).contains(current.score))
                for bit in [1, 2, 4, 8] where mask & bit == 0 && (counted || bit != 4) {
                    #expect(try result(mask | bit).score > current.score, "Meeting one more indicator raises the score")
                }
            }
        }
        for result in results where result.score == 100 { #expect(result.rating == .good) }
        for lhs in results {
            for rhs in results where lhs.score > rhs.score {
                #expect(try #require(rank[lhs.rating]) >= #require(rank[rhs.rating]), "\(lhs) vs \(rhs)")
            }
        }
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
