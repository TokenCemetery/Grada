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
        #expect(quality == SleepScore.Quality(asleep: 480 * 60, wakeAfterOnset: 0))
    }

    @Test func awakePeriodCountsLikeAGap() throws {
        let gap = try #require(SleepScore.quality([minutes(0, 100, .core), minutes(110, 200, .deep)]))
        let awake = try #require(SleepScore.quality([minutes(0, 100, .core), minutes(100, 110, .awake), minutes(110, 200, .deep)]))
        #expect(awake == gap)
        #expect(gap == SleepScore.Quality(asleep: 190 * 60, wakeAfterOnset: 600))
        // Lying awake before falling asleep and after the final wake-up isn't WASO.
        let edges = try #require(SleepScore.quality([minutes(-30, 0, .awake), minutes(0, 100, .core), minutes(100, 110, .awake),
                                                     minutes(110, 200, .deep), minutes(200, 260, .awake)]))
        #expect(edges == gap)
    }

    @Test(arguments: [
        // Overlapping: 0–300 and 200–480 are one stretch of 480 minutes.
        ([(0.0, 300.0, SleepStage.core), (200, 480, .deep)], 480.0, 0.0),
        // Nested.
        ([(0, 480, .core), (60, 120, .deep)], 480, 0),
        // Duplicate.
        ([(0, 240, .core), (0, 240, .core), (240, 480, .rem)], 480, 0),
        // Unsorted: 0–250 and 300–480, with 50 minutes awake between.
        ([(300, 480, .rem), (0, 200, .core), (200, 250, .deep)], 430, 50),
        // A nested period ends before the one holding it; the gap after is measured from the outer end: 480–500.
        ([(0, 480, .core), (60, 120, .deep), (500, 560, .rem)], 540, 20),
        // Same start, the shorter one first.
        ([(0, 60, .deep), (0, 300, .core), (310, 400, .rem)], 390, 10),
    ] as [([(Double, Double, SleepStage?)], Double, Double)])
    func overlappingPeriodsCountOnce(night: [(Double, Double, SleepStage?)], asleep: Double, wake: Double) throws {
        let quality = try #require(SleepScore.quality(night.map { minutes($0.0, $0.1, $0.2) }))
        #expect(quality == SleepScore.Quality(asleep: asleep * 60, wakeAfterOnset: wake * 60))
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
        }
    }

    /// A staged night with an unstaged stretch in the middle, as a source that writes "asleep, unspecified" when it
    /// can't tell the stage would record. That stretch is recorded sleep, not time awake.
    @Test func unstagedStretchInAStagedNight() throws {
        let quality = try #require(SleepScore.quality([minutes(0, 120, .core), minutes(120, 360, nil), minutes(360, 480, .rem)]))
        #expect(quality.wakeAfterOnset == 0)
        #expect(quality.asleep == 480 * 60)
        // An unstaged period overlapping staged ones changes nothing.
        let overlapped = try #require(SleepScore.quality([minutes(0, 240, .core), minutes(0, 480, nil), minutes(240, 480, .rem)]))
        #expect(overlapped == SleepScore.Quality(asleep: 480 * 60, wakeAfterOnset: 0))
        // A gap between unstaged and staged sleep is time awake, as between staged periods.
        let apart = try #require(SleepScore.quality([minutes(0, 30, nil), minutes(60, 480, .core)]))
        #expect(apart == SleepScore.Quality(asleep: 450 * 60, wakeAfterOnset: 30 * 60))
    }

    // MARK: quality(night)

    @Test func stageTotalsWithoutSleepGiveNoQuality() {
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800], unspecified: 0)) == nil)
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800, .deep: 0, .core: 0, .rem: 0], unspecified: 0)) == nil)
        #expect(SleepScore.quality(SleepNight(wakeDay: start, stages: [.awake: 1800], unspecified: 7 * hour)) == nil)
    }

    @Test func stageTotalsAreAsleepAndAwake() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: hour, .core: 4 * hour, .rem: 1.5 * hour, .awake: 900], unspecified: 0)
        #expect(SleepScore.quality(night) == SleepScore.Quality(asleep: 6.5 * hour, wakeAfterOnset: 900))
        let coreOnly = SleepNight(wakeDay: start, stages: [.core: 6 * hour], unspecified: 0)
        #expect(SleepScore.quality(coreOnly) == SleepScore.Quality(asleep: 6 * hour, wakeAfterOnset: 0))
    }

    /// Asleep time is all of the night's sleep, unspecified included, and matches the night's own asleep total.
    @Test func stageTotalsCountUnspecifiedSleep() throws {
        let night = SleepNight(wakeDay: start, stages: [.deep: hour, .core: 3 * hour, .awake: 600], unspecified: 3 * hour)
        let quality = try #require(SleepScore.quality(night))
        #expect(quality.asleep == night.asleep)
        #expect(quality.asleep == 7 * hour)
        #expect(quality.wakeAfterOnset == 600)
    }

    // MARK: parts

    /// Hirshkowitz et al. 2015, Fig. 1: all points in the recommended hours, none from the hours not recommended.
    @Test(arguments: [
        (7.0, 30 as Int?, 1.0), (9, 30, 1), (6.5, 30, 0.5), (6, 30, 0), (3, 30, 0), (9.5, 30, 0.5), (10, 30, 0), (14, 30, 0),
        (8, nil, 1), (9.5, nil, 0.5), (9.5, 26, 0.5),
        (6.5, 25, 0.5), (10, 25, 0.5), (11, 25, 0),
        (9, 64, 1), (8, 65, 1), (8.5, 65, 0.5), (9, 65, 0), (6, 65, 0.5), (5, 65, 0),
    ])
    func durationShares(hours: Double, age: Int?, share: Double) {
        #expect(abs(SleepScore.durationShare(hours * hour, age: age) - share) < 0.000_1)
    }

    /// Minutes later than usual; earlier costs nothing.
    @Test(arguments: [(-300.0, 1.0), (0, 1), (30, 1), (60, 0.5), (90, 0), (600, 0)])
    func bedtimeShares(late: Double, share: Double) {
        #expect(abs(SleepScore.bedtimeShare(delay: late * 60) - share) < 0.000_1)
    }

    /// Ohayon et al. 2017, Fig. 4. From 65 the panel agreed on no upper limit, so half stays.
    @Test(arguments: [
        (0.0, 30 as Int?, 1.0), (20, 30, 1), (30.5, 30, 0.5), (41, 30, 0), (300, 30, 0), (30.5, nil, 0.5), (41, 64, 0),
        (30, 65, 1), (45, 65, 0.75), (60, 65, 0.5), (300, 65, 0.5),
    ])
    func timeAwakeShares(minutes: Double, age: Int?, share: Double) {
        #expect(abs(SleepScore.timeAwakeShare(minutes * 60, age: age) - share) < 0.000_1)
    }

    /// Starts on both sides of midnight compare, and one odd night doesn't move the usual time.
    @Test func usualBedtimeIsTheMedian() {
        let previous: [TimeInterval] = [-1800, 1800, -600, 600, 0]
        #expect(SleepScore.bedtimeDelay(start: 1200, previous: previous) == 1200)
        #expect(SleepScore.bedtimeDelay(start: -1200, previous: previous) == -1200)
        #expect(SleepScore.bedtimeDelay(start: 0, previous: [-1800, -600, 0, 600, 8 * hour]) == 0)
        #expect(SleepScore.bedtimeDelay(start: 0, previous: Array(previous.dropLast())) == nil, "Four nights are too few")
    }

    // MARK: score

    @Test func noScoreWithoutQuality() {
        #expect(SleepScore.score(quality: nil, bedtimeDelay: 0, age: 30) == nil)
    }

    /// Hours asleep, minutes late (nil without a usual time) and minutes awake.
    @Test(arguments: [
        (8.0, 0.0 as Double?, 0.0, 100, DayRating.good, "Full points"),
        (6.5, 0, 0, 75, .fair, "Short sleep"),
        (9.5, 0, 0, 75, .fair, "Long sleep"),
        (5, 0, 0, 50, .poor, "Short sleep"),
        (12, 0, 0, 50, .poor, "Long sleep"),
        (8, 60, 0, 85, .good, "Late bedtime"),
        (8, 90, 0, 70, .fair, "Late bedtime"),
        (8, 0, 90, 80, .fair, "Long time awake"),
        (8, 90, 90, 50, .poor, "Late bedtime"),
        (6.5, 90, 0, 45, .poor, "Late bedtime"),
        (5, 90, 90, 0, .poor, "Short sleep"),
        // Without a usual time the other 70 points are the whole score.
        (8, nil, 0, 100, .good, "Full points"),
        (8, nil, 41, 71, .fair, "Long time awake"),
        (6.5, nil, 0, 64, .fair, "Short sleep"),
        (5, nil, 0, 29, .poor, "Short sleep"),
    ])
    func partsAddUp(hours: Double, late: Double?, awake: Double, score: Int, rating: DayRating, reason: String) throws {
        let quality = SleepScore.Quality(asleep: hours * hour, wakeAfterOnset: awake * 60)
        let result = try #require(SleepScore.score(quality: quality, bedtimeDelay: late.map { $0 * 60 }, age: 30))
        #expect(result.score == score)
        #expect(result.rating == rating)
        #expect(result.reason == reason)
    }

    /// One more minute of anything moves the score by at most 1 point, or 2 with rounding.
    @Test func noCliffs() throws {
        func score(_ asleep: Double, _ late: Double, _ awake: Double) throws -> Int {
            try #require(SleepScore.score(quality: .init(asleep: asleep * 60, wakeAfterOnset: awake * 60), bedtimeDelay: late * 60, age: 30)).score
        }
        for minute in stride(from: 0.0, to: 900, by: 1) {
            #expect(abs(try score(minute, 0, 0) - score(minute + 1, 0, 0)) <= 2)
            #expect(abs(try score(480, minute, 0) - score(480, minute + 1, 0)) <= 2)
            #expect(abs(try score(480, 0, minute) - score(480, 0, minute + 1)) <= 2)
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
