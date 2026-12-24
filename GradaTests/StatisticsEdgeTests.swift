import Foundation
import SwiftData
import Testing
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaPresentation

// Edge cases for journal tag comparison (#244). Expectations come from the cited source (Student's t) or from what a
// reader of the card needs: finite values, no jumps for one more unit, no change shown as 0, order and side don't
// matter.

/// Deterministic generator for property checks (PCG multiplier), so failures reproduce.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// A Gregorian calendar in a fixed time zone.
private func gregorian(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func dayKey(_ date: Date, _ calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}

/// The first 2026 daylight-saving change in `calendar`'s zone that moves clocks `forward` (or back), read from the
/// system time zone database and required to fall at midnight: 00:00 → 01:00 forward, 24:00 → 23:00 back (#254).
private func midnightChange(_ calendar: Calendar, forward: Bool) throws -> Date {
    let zone = calendar.timeZone
    var after = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    var change: Date?
    while change == nil, let next = zone.nextDaylightSavingTimeTransition(after: after), calendar.component(.year, from: next) == 2026 {
        let gained = zone.daylightSavingTimeOffset(for: next) > zone.daylightSavingTimeOffset(for: next.addingTimeInterval(-1))
        if gained == forward { change = next }
        after = next
    }
    let found = try #require(change, "No 2026 change \(forward ? "forward" : "back") in \(zone.identifier)")
    let before = calendar.dateComponents([.day, .hour, .minute], from: found.addingTimeInterval(-60))
    let at = calendar.dateComponents([.day, .hour, .minute], from: found)
    try #require(before.hour == 23 && before.minute == 59, "\(before)")
    try #require(forward ? at.hour == 1 && at.minute == 0 && at.day != before.day : at.hour == 23 && at.minute == 0 && at.day == before.day,
                 "\(at)")
    return found
}

/// Noon on the day a `midnightChange` happens: the day that starts at 01:00, or the day with 23:00 twice.
private func midnightChangeDayNoon(_ calendar: Calendar, forward: Bool) throws -> Date {
    calendar.date(bySettingHour: 12, minute: 0, second: 0, of: try midnightChange(calendar, forward: forward))!
}

// MARK: - Tag effect and shared statistics

struct TagEffectEdgeTests {
    /// Student's t, two-sided 95%, for 1 to 120 degrees of freedom, to 4 decimals (as in published tables, e.g.
    /// t(31) = 2.0395, t(35) = 2.0301, t(40) = 2.0211, t(60) = 2.0003, t(120) = 1.9799).
    static let publishedT: [Double] = [
        12.7062, 4.3027, 3.1824, 2.7764, 2.5706, 2.4469, 2.3646, 2.3060, 2.2622, 2.2281,
        2.2010, 2.1788, 2.1604, 2.1448, 2.1314, 2.1199, 2.1098, 2.1009, 2.0930, 2.0860,
        2.0796, 2.0739, 2.0687, 2.0639, 2.0595, 2.0555, 2.0518, 2.0484, 2.0452, 2.0423,
        2.0395, 2.0369, 2.0345, 2.0322, 2.0301, 2.0281, 2.0262, 2.0244, 2.0227, 2.0211,
        2.0195, 2.0181, 2.0167, 2.0154, 2.0141, 2.0129, 2.0117, 2.0106, 2.0096, 2.0086,
        2.0076, 2.0066, 2.0057, 2.0049, 2.0040, 2.0032, 2.0025, 2.0017, 2.0010, 2.0003,
        1.9996, 1.9990, 1.9983, 1.9977, 1.9971, 1.9966, 1.9960, 1.9955, 1.9949, 1.9944,
        1.9939, 1.9935, 1.9930, 1.9925, 1.9921, 1.9917, 1.9913, 1.9908, 1.9905, 1.9901,
        1.9897, 1.9893, 1.9890, 1.9886, 1.9883, 1.9879, 1.9876, 1.9873, 1.9870, 1.9867,
        1.9864, 1.9861, 1.9858, 1.9855, 1.9853, 1.9850, 1.9847, 1.9845, 1.9842, 1.9840,
        1.9837, 1.9835, 1.9833, 1.9830, 1.9828, 1.9826, 1.9824, 1.9822, 1.9820, 1.9818,
        1.9816, 1.9814, 1.9812, 1.9810, 1.9808, 1.9806, 1.9804, 1.9803, 1.9801, 1.9799,
    ]

    @Test func standardDeviationNeedsTwoValuesAndConstantsHaveNone() throws {
        #expect(MonthSummary.standardDeviation([]) == nil)
        #expect(MonthSummary.standardDeviation([7, 7, 7, 7]) == 0)
        #expect(try #require(MonthSummary.standardDeviation(Array(repeating: 50.4, count: 5))) < 1e-12)
    }

    @Test(arguments: Array(zip(1...120, TagEffectEdgeTests.publishedT)))
    func criticalTMatchesPublishedTable(degrees: Int, published: Double) {
        #expect(abs(TagEffect.criticalT(Double(degrees)) - published) <= 0.002, "t(\(degrees))")
    }

    /// Fractional Welch degrees land between the neighbouring whole ones.
    @Test(arguments: [1.5, 8.9, 29.5, 30.5, 59.9])
    func fractionalDegreesLieBetweenTheirNeighbours(degrees: Double) {
        let t = TagEffect.criticalT(degrees)
        #expect(t <= TagEffect.criticalT(degrees.rounded(.down)) && t >= TagEffect.criticalT(degrees.rounded(.up)))
        #expect(t >= Self.publishedT[Int(degrees)] - 0.002, "At least t of the next whole degree")
    }

    /// Never produced by Welch's formula, but the value must still be usable.
    @Test(arguments: [0, 0.3, -5, -1e19, .infinity, .nan])
    func degenerateDegreesGiveAUsableValue(degrees: Double) {
        let t = TagEffect.criticalT(degrees)
        #expect(t.isFinite && t >= 1.95)
    }

    /// Past `Int.max` the whole-degree conversion would trap; such degrees use the normal value (#252).
    @Test func degreesBeyondIntMaxUseTheNormalValue() {
        #expect(TagEffect.criticalT(1e19) == 1.96)
    }

    @Test func criticalTNeverRises() {
        let values = stride(from: 1.0, through: 200, by: 0.25).map(TagEffect.criticalT)
        #expect(zip(values, values.dropFirst()).allSatisfy { $1 <= $0 })
    }

    @Test func welchNeedsTwoValuesASide() {
        #expect(TagEffect.welchHalfWidth([5], [1, 2, 3]) == nil)
        #expect(TagEffect.welchHalfWidth([1, 2, 3], [5]) == nil)
        #expect(TagEffect.welchHalfWidth([4, 4], [9, 9, 9]) == 0)
    }

    /// Each side's variance is 2.5, over 5 values 0.5, so the standard error is 1; Welch's degrees are
    /// 1² / (0.25/4 + 0.25/4) = 8, and t(8) = 2.306.
    @Test func welchOnTwoEquallySpreadSamples() throws {
        let halfWidth = try #require(TagEffect.welchHalfWidth([10, 11, 12, 13, 14], [30, 31, 32, 33, 34]))
        #expect(abs(halfWidth - 2.306) < 0.001)
    }

    /// With one side constant, Welch's degrees are the other side's count − 1: 4, t(4) = 2.776, standard error √0.5.
    @Test func welchWithOneConstantSide() throws {
        let halfWidth = try #require(TagEffect.welchHalfWidth([10, 11, 12, 13, 14], [5, 5, 5, 5, 5]))
        #expect(abs(halfWidth - 2.7764 * 0.5.squareRoot()) < 0.002)
    }

    private func sample(_ generator: inout SeededGenerator, count: ClosedRange<Int> = 2...40) -> [Double] {
        let mean = Double.random(in: 20...100, using: &generator), spread = Double.random(in: 0...20, using: &generator)
        return (0..<Int.random(in: count, using: &generator)).map { _ in mean + Double.random(in: -spread...spread, using: &generator) }
    }

    /// The half-width is a width: never negative, the same whichever sample comes first, and unchanged when both move.
    @Test func welchIsNonNegativeSymmetricAndShiftInvariant() throws {
        var generator = SeededGenerator(state: 161)
        for _ in 0..<500 {
            let (a, b) = (sample(&generator), sample(&generator))
            let width = try #require(TagEffect.welchHalfWidth(a, b))
            #expect(width >= 0)
            #expect(TagEffect.welchHalfWidth(b, a) == width)
            let shifted = try #require(TagEffect.welchHalfWidth(a.map { $0 + 1_000 }, b.map { $0 + 1_000 }))
            #expect(abs(shifted - width) <= 1e-6 * max(1, width), "\(a) \(b)")
        }
    }

    @Test func fourNightsAgainstFiveIsNotEnough() {
        let row = TagEffect.row(.hrv, with: [40, 41, 42, 43], without: [60, 61, 62, 63, 64])
        #expect(row == TagEffect.Row(metric: .hrv, with: nil, without: nil, nightsWith: 4, nightsWithout: 5, change: .notEnough))
        #expect(TagEffect.row(.hrv, with: [40, 41, 42, 43, 44], without: [60, 61, 62, 63, 64]).change == .changed(-20))
    }

    @Test func constantSamples() {
        #expect(TagEffect.row(.sleepingHeartRate, with: Array(repeating: 52, count: 5), without: Array(repeating: 52, count: 6)).change
            == .withinVariation)
        #expect(TagEffect.row(.hrv, with: Array(repeating: 45, count: 5), without: Array(repeating: 50, count: 5)).change
            == .changed(-5))
    }

    /// Samples without spread that differ by less than the card can show (under half of 1 ms, 1 bpm or 1 minute, which
    /// rounds to 0) aren't a change.
    @Test(arguments: [(TagEffect.Metric.hrv, 50.4, 50.0), (.sleepingHeartRate, 52.3, 52), (.sleep, 25_220, 25_200),
                      (.awake, 1_800, 1_820)])
    func differenceBelowTheResolutionIsNotAChange(metric: TagEffect.Metric, with: Double, without: Double) {
        let row = TagEffect.row(metric, with: Array(repeating: with, count: 5), without: Array(repeating: without, count: 5))
        #expect(row.change == .withinVariation)
    }

    /// Constant samples half a display unit apart show as 1 ms, 1 bpm or 1m and change; just under half they don't (#253).
    @Test(arguments: [(TagEffect.Metric.hrv, 50.0, 50.5, 50.49, "HRV ↑ 1 ms"), (.sleepingHeartRate, 52, 52.5, 52.49, "Sleeping HR ↑ 1 bpm"),
                      (.sleep, 25_200, 25_230, 25_229, "Sleep ↑ 1m"), (.awake, 1_800, 1_770, 1_771, "Awake ↓ 1m")])
    func smallestShownDifference(metric: TagEffect.Metric, without: Double, shown: Double, underHalf: Double, caption: String) {
        let untagged = Array(repeating: without, count: 5)
        let row = TagEffect.row(metric, with: Array(repeating: shown, count: 5), without: untagged)
        #expect(row.change == .changed(shown - without))
        #expect(TagEffect.caption([row]) == "Night after: \(caption)")
        #expect(TagEffect.row(metric, with: Array(repeating: underHalf, count: 5), without: untagged).change == .withinVariation)
    }

    /// Whole-bpm sleeping heart rates: 5 of 12 tagged nights at 51 and the rest at 50, against 40 nights at 50. The
    /// difference, 0.42 bpm, is past Welch's 2.201 × 0.149 = 0.33, but the card would show "↑ 0 bpm".
    @Test func changeShownAsZeroIsNotReported() {
        let row = TagEffect.row(.sleepingHeartRate, with: Array(repeating: 51, count: 5) + Array(repeating: 50, count: 7),
                                without: Array(repeating: 50, count: 40))
        let caption = TagEffect.caption([row])
        #expect(!caption.contains(" 0 bpm"), "\(caption)")
        let hrv = TagEffect.caption([TagEffect.row(.hrv, with: Array(repeating: 50.4, count: 5), without: Array(repeating: 50, count: 5))])
        #expect(!hrv.contains(" 0 ms"), "\(hrv)")
    }

    /// Swapping the sides only flips the sign: same verdict, same size.
    @Test func swappingSidesFlipsOnlyTheSign() {
        var generator = SeededGenerator(state: 103)
        for _ in 0..<500 {
            let (a, b) = (sample(&generator, count: 3...30), sample(&generator, count: 3...30))
            let (forward, backward) = (TagEffect.row(.hrv, with: a, without: b), TagEffect.row(.hrv, with: b, without: a))
            #expect(forward.with == backward.without && forward.without == backward.with)
            #expect(forward.nightsWith == backward.nightsWithout && forward.nightsWithout == backward.nightsWith)
            switch (forward.change, backward.change) {
            case (.changed(let there), .changed(let back)): #expect(there == -back)
            default: #expect(forward.change == backward.change, "\(a) \(b)")
            }
        }
    }

    // effects

    private let calendar = gregorian("America/New_York")
    /// 2026-06-15 12:00 in New York.
    private let now = Date(timeIntervalSinceReferenceDate: 803_232_000)
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }
    private func key(_ offset: Int) -> String { dayKey(day(offset), calendar) }
    private func effects(_ logged: [String: Set<JournalTag>], _ nights: [Date: [TagEffect.Metric: Double]]) -> [JournalTag: [TagEffect.Row]] {
        TagEffect.effects(logged: logged, nights: nights, calendar: calendar, now: now)
    }
    private func hrvRow(_ logged: [String: Set<JournalTag>], _ nights: [Date: [TagEffect.Metric: Double]]) throws -> TagEffect.Row {
        try #require(effects(logged, nights)[.alcohol]?.first { $0.metric == .hrv })
    }

    /// A tag on day D is followed by the night that ends on D + 1: yesterday's tag by last night, today's by a
    /// night that hasn't happened.
    @Test func tagPairsWithTheNightAfter() throws {
        #expect(try hrvRow([key(-1): [.alcohol]], [day(0): [.hrv: 40]]).nightsWith == 1)
        #expect(try hrvRow([key(-1): [.alcohol]], [day(-1): [.hrv: 40]]).nightsWith == 0, "Not the night before")
        #expect(try hrvRow([key(0): [.alcohol]], [day(1): [.hrv: 40], day(0): [.hrv: 40]]).nightsWith == 0)
    }

    @Test func windowIsNinetyDays() throws {
        #expect(try hrvRow([key(-90): [.alcohol]], [day(-89): [.hrv: 40]]).nightsWith == 1)
        #expect(try hrvRow([key(-91): [.alcohol]], [day(-90): [.hrv: 40]]).nightsWith == 0)
    }

    @Test(arguments: [JournalTag.illness, .nightShift])
    func excludedTagLeavesTheDayOutOfBothSides(excluded: JournalTag) throws {
        let row = try hrvRow([key(-2): [.alcohol, excluded], key(-3): [excluded]], [day(-1): [.hrv: 40], day(-2): [.hrv: 60]])
        #expect(row.nightsWith == 0 && row.nightsWithout == 0)
    }

    @Test func journalingDecidesTheSide() throws {
        let nights: [Date: [TagEffect.Metric: Double]] = [day(0): [.hrv: 40], day(-1): [.hrv: 60]]
        let row = try hrvRow([key(-1): []], nights)
        #expect(row.nightsWith == 0 && row.nightsWithout == 1, "Journaled without tags counts as without; unjournaled on neither")
    }

    @Test func missingMetricDropsOnlyThatMetric() throws {
        let rows = try #require(effects([key(-1): [], key(-2): []], [day(0): [.hrv: 50], day(-1): [.hrv: 52, .sleepingHeartRate: 55]])[.alcohol])
        #expect(rows.map(\.nightsWithout) == [2, 1, 0, 0])
    }

    @Test func everyComparedTagHasItsRowsInOrder() {
        let result = effects([:], [:])
        #expect(Set(result.keys) == [.alcohol, .caffeine])
        #expect(result[.alcohol]?.map(\.metric) == [.hrv, .sleepingHeartRate, .sleep, .rem])
        #expect(result[.caffeine]?.map(\.metric) == [.sleep, .deep, .awake])
        #expect(result.values.joined().allSatisfy { $0.change == .notEnough && $0.nightsWith == 0 && $0.nightsWithout == 0 })
    }

    /// Twelve days from `firstNoon` (local noon): the first 6 journaled without alcohol (nights 60/61), the last 6
    /// with (nights 40/41), the last of them yesterday. Nights are keyed by the start of each calendar day.
    private func pairsAcrossTheChange(_ calendar: Calendar, firstNoon: Date) throws -> TagEffect.Row {
        var logged: [String: Set<JournalTag>] = [:]
        var nights: [Date: [TagEffect.Metric: Double]] = [:]
        for index in 0..<12 {
            let noon = firstNoon.addingTimeInterval(Double(index) * 86_400)
            let nightAfter = calendar.startOfDay(for: noon.addingTimeInterval(86_400))
            logged[dayKey(noon, calendar)] = index >= 6 ? [.alcohol] : []
            nights[nightAfter] = [.hrv: (index >= 6 ? 40 : 60) + Double(index % 2)]
        }
        let now = firstNoon.addingTimeInterval(12 * 86_400)
        return try #require(TagEffect.effects(logged: logged, nights: nights, calendar: calendar, now: now)[.alcohol]?.first)
    }

    /// New York: clocks forward on 2026-03-08 and back on 2026-11-01. Santiago: forward at midnight on 2026-09-06,
    /// so that day starts at 01:00.
    @Test(arguments: [("America/New_York", 793_731_600.0), ("America/New_York", 814_377_600), ("America/Santiago", 809_539_200)])
    func daysPairWithNightsAcrossDaylightSaving(zone: String, firstNoon: Double) throws {
        let row = try pairsAcrossTheChange(gregorian(zone), firstNoon: Date(timeIntervalSinceReferenceDate: firstNoon))
        #expect(row.nightsWith == 6, "\(row.nightsWith) nights with")
        #expect(row.nightsWithout == 6)
        #expect(row.with == 40.5, "\(String(describing: row.with))")
        #expect(row.without == 60.5)
    }

    /// Santiago's two 2026 changes, both at midnight: forward on 6 September (that day starts at 01:00), back at the
    /// end of 4 April (23:00 comes twice). Opened on the day of the change and the 3 days after, every day still
    /// pairs with its night (#254).
    @Test(arguments: [true, false])
    func daysPairWithNightsWhenOpenedAroundAMidnightChange(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        for daysAfter in 0...3 {
            let firstNoon = changeDayNoon.addingTimeInterval(Double(daysAfter - 12) * 86_400)
            let row = try pairsAcrossTheChange(calendar, firstNoon: firstNoon)
            #expect(row.nightsWith == 6 && row.nightsWithout == 6, "\(daysAfter) days after: \(row.nightsWith) with, \(row.nightsWithout) without")
            #expect(row.with == 40.5 && row.without == 60.5, "\(daysAfter) days after")
        }
    }

    /// Swapping which journaled days have the tag swaps the sides and flips only the sign.
    @Test func swappingTaggedDaysFlipsOnlyTheSign() throws {
        var generator = SeededGenerator(state: 239)
        for _ in 0..<50 {
            var logged: [String: Set<JournalTag>] = [:], swapped: [String: Set<JournalTag>] = [:]
            var nights: [Date: [TagEffect.Metric: Double]] = [:]
            for offset in 1...60 {
                let drank = Bool.random(using: &generator)
                logged[key(-offset)] = drank ? [.alcohol] : []
                swapped[key(-offset)] = drank ? [] : [.alcohol]
                nights[day(-offset + 1)] = [.hrv: Double.random(in: 30...70, using: &generator) + (drank ? -8 : 0),
                                            .sleepingHeartRate: Double.random(in: 48...60, using: &generator)]
            }
            let forward = try #require(effects(logged, nights)[.alcohol]), backward = try #require(effects(swapped, nights)[.alcohol])
            for (there, back) in zip(forward, backward) {
                #expect(there.nightsWith == back.nightsWithout && there.with == back.without)
                switch (there.change, back.change) {
                case (.changed(let a), .changed(let b)): #expect(a == -b)
                default: #expect(there.change == back.change)
                }
            }
        }
    }

    // caption

    private func row(_ metric: TagEffect.Metric, _ change: TagEffect.Change, with: Int = 8, without: Int = 20) -> TagEffect.Row {
        TagEffect.Row(metric: metric, with: nil, without: nil, nightsWith: with, nightsWithout: without, change: change)
    }

    @Test func captionCountsLoggedDays() {
        #expect(TagEffect.caption([]) == "Night after: 0 of 5 days logged")
        #expect(TagEffect.caption([row(.hrv, .notEnough, with: 3), row(.rem, .notEnough, with: 1)]) == "Night after: 3 of 5 days logged")
        #expect(TagEffect.caption([row(.hrv, .notEnough, with: 5, without: 2)]) == "Night after: needs more nights to compare")
    }

    @Test func captionWithoutChanges() {
        #expect(TagEffect.caption([row(.hrv, .withinVariation), row(.sleep, .withinVariation), row(.rem, .notEnough)])
            == "Night after: no clear change")
    }

    @Test func captionListsChangesInOrderWithUnits() {
        let rows = [row(.sleepingHeartRate, .changed(2.6)), row(.sleep, .changed(3_900)), row(.deep, .changed(-2_700)),
                    row(.awake, .changed(600))]
        #expect(TagEffect.caption(rows) == "Night after: Sleeping HR ↑ 3 bpm · Sleep ↑ 1h 05m · Deep sleep ↓ 45m · Awake ↑ 10m")
    }
}

// MARK: - Days stepped across a midnight daylight-saving change

/// Same defect as #254 outside the journal (#255): day lists, day loops, stored heart rate by day and goal weeks that
/// step from a day start that is 01:00.
struct MidnightDaylightSavingTests {
    /// The second strong week raises the goal on the local week start even when clocks change at midnight.
    @Test(arguments: [true, false])
    func goalWeekBeforeAMidnightChangeIsMeasured(forward: Bool) throws {
        var calendar = gregorian("America/Santiago")
        let change = try midnightChange(calendar, forward: forward)
        let boundary = calendar.startOfDay(for: change.addingTimeInterval(3_600))
        calendar.firstWeekday = calendar.component(.weekday, from: boundary)
        let boundaryNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: boundary)!
        let dayStart = { (offset: Int) in calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: boundaryNoon)!) }
        let entry = GoalEntry(metric: .steps, value: 8_000, effectiveFrom: dayStart(-14), reason: .preset)
        let daily = Dictionary(uniqueKeysWithValues: (1...14).map { (dayStart(-$0), 9_000.0) })
        let result = Goals.review(entry, daily: daily, today: boundaryNoon, calendar: calendar, increaseVeto: false)
        #expect(result.changes == [GoalEntry(metric: .steps, value: 8_250, effectiveFrom: boundary, reason: .automatic)])
    }

    /// Lists of the last days, as the cards, stored data and trends build them, opened at the start, at noon and at
    /// the end of Santiago's change day and the 3 days after: each entry is its day's start, ending on the open day.
    @Test(arguments: [true, false])
    func lastDaysStartEachDayAroundAMidnightChange(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        for daysAfter in 0...3 {
            let noon = changeDayNoon.addingTimeInterval(Double(daysAfter) * 86_400)
            let expected = (0..<10).reversed().map { dayStartFromNoon(-$0, noon, calendar) }
            for now in [calendar.startOfDay(for: noon), noon, dayStartFromNoon(1, noon, calendar).addingTimeInterval(-1)] {
                #expect(calendar.dayStarts(10, endingOn: now) == expected, "\(daysAfter) days after, at \(now)")
                var builder = SnapshotBuilder(source: SampleDataSource())
                builder.calendar = calendar
                builder.now = now
                #expect(builder.lastDays(10) == expected, "\(daysAfter) days after, at \(now)")
            }
        }
    }

    /// A past day's cards and trends end at the start of the next day: Santiago's forward change day runs 23 hours,
    /// its change back 25. Its distance from today counts every day, though from 01:00 each later midnight is less
    /// than whole days away, so the past day's series end on it rather than the day after.
    @Test(arguments: [true, false])
    func pastChangeDayEndsAtTheNextDayStart(forward: Bool) throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        let start = calendar.startOfDay(for: changeDayNoon), end = dayStartFromNoon(1, changeDayNoon, calendar)
        #expect(end.timeIntervalSince(start) == (forward ? 23 : 25) * 3_600)
        for offset in -3...3 {
            #expect(calendar.days(from: start, to: dayStartFromNoon(offset, changeDayNoon, calendar)) == offset, "\(offset) days on")
            #expect(calendar.days(from: dayStartFromNoon(offset, changeDayNoon, calendar), to: start) == -offset, "\(offset) days on")
        }
        let todayNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let daysAgo = Int((todayNoon.timeIntervalSince(changeDayNoon) / 86_400).rounded())
        let past = try #require(PastDaySource.asOf(changeDayNoon, base: SampleDataSource(), calendar: calendar) as? PastDaySource)
        #expect(past.daysAgo == daysAgo)
        #expect(past.dayEnd == end)
        #expect(SnapshotBuilder.forDay(changeDayNoon, source: SampleDataSource(), calendar: calendar).now == end.addingTimeInterval(-1))
    }

    /// Heart rate by day across the change: the first source has the 2 days before it, the second every day. Each
    /// later day still comes from the second source instead of being dropped.
    @MainActor
    @Test(arguments: [true, false])
    func storedHeartRateKeepsEachDayAroundAMidnightChange(forward: Bool) async throws {
        let calendar = gregorian("America/Santiago")
        let changeDayNoon = try midnightChangeDayNoon(calendar, forward: forward)
        let days = (-2...2).map { dayStartFromNoon($0, changeDayNoon, calendar) }
        let interval = DateInterval(start: days[0], end: dayStartFromNoon(3, changeDayNoon, calendar))
        #expect(calendar.dayStarts(in: interval) == days)

        let first = HeartRateSource(id: "first"), second = HeartRateSource(id: "second")
        first.values = days.prefix(2).map { TimedValue(date: $0.addingTimeInterval(10 * 3_600), value: 1) }
        second.values = days.map { TimedValue(date: $0.addingTimeInterval(10 * 3_600), value: 2) }
        let container = try ModelContainer(for: HomeCard.self, DaySummary.self, WorkoutRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var stored = StoredHealthData(container: container, sources: [first, second])
        stored.calendar = calendar
        let values = try await stored.heartRate(in: interval)
        #expect(values.map(\.value) == [1, 1, 2, 2, 2])
        #expect(values.map { calendar.startOfDay(for: $0.date) } == days)
    }

    /// Goals adjust on week starts. Set from the day before the week the change starts (forward) or ends (back)
    /// through 3 days after, a goal's first review comes after a full week. Two strong weeks at a target raise it on
    /// the week start, whichever of the next four days the app opens.
    @Test(arguments: [true, false])
    func goalAdjustmentsStayOnWeekStartsAroundAMidnightChange(forward: Bool) throws {
        var calendar = gregorian("America/Santiago")
        let change = try midnightChange(calendar, forward: forward)
        let boundary = calendar.startOfDay(for: change.addingTimeInterval(3_600))
        calendar.firstWeekday = calendar.component(.weekday, from: boundary)
        let boundaryNoon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: boundary)!
        let day = { (offset: Int) in dayStartFromNoon(offset, boundaryNoon, calendar) }
        for offset in -1...3 {
            #expect(Goals.adjustmentDate(after: day(offset), calendar: calendar) == day(offset <= 0 ? 7 : 14), "set \(offset) days on")
        }

        let entry = GoalEntry(metric: .steps, value: 8_000, effectiveFrom: day(-14), reason: .preset)
        let daily = Dictionary(uniqueKeysWithValues: (-21...17).map { (day($0), 50_000.0) })
        for daysAfter in 0...3 {
            let result = Goals.review(entry, daily: daily, today: day(14 + daysAfter), calendar: calendar, increaseVeto: false)
            #expect(result.changes.map(\.effectiveFrom) == [0, 14].map(day), "opened \(daysAfter) days after")
        }
    }
}

/// Start of the day `offset` days from `noon`'s, found by elapsed time rather than calendar steps: noon plus whole
/// days of seconds stays within an hour of noon whatever the clock changes in between.
private func dayStartFromNoon(_ offset: Int, _ noon: Date, _ calendar: Calendar) -> Date {
    calendar.startOfDay(for: noon.addingTimeInterval(Double(offset) * 86_400))
}

/// A live source with fixed heart rate, to see which source each day's heart rate comes from.
private final class HeartRateSource: HealthSource {
    let id: String
    var values: [TimedValue] = []
    init(id: String) { self.id = id }
    var name: String { id }
    var isAvailable: Bool { true }
    func requestAuthorization() async throws {}
    func earliestSampleDate() async throws -> Date? { nil }
    func batch(for days: DateInterval) async throws -> HealthBatch { HealthBatch(days: days) }
    func heartRate(in interval: DateInterval) async throws -> [TimedValue] { values.filter { interval.contains($0.date) } }
    func sleepPeriods(in interval: DateInterval) async throws -> [SleepPeriod] { [] }
    func hourly(_ metric: QuantityMetric, in interval: DateInterval) async throws -> [TimedValue] { [] }
    func workoutDetail(_ summary: WorkoutSummary) async throws -> WorkoutDetail { WorkoutDetail() }
    func highestHeartRate(days: Int) async throws -> Double? { nil }
    func age() -> Int? { nil }
    func biologicalSex() -> BiologicalSex? { nil }
}
