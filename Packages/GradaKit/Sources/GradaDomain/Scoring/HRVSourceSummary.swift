import Foundation

/// Where the overnight HRV behind Health Status and Recovery came from (#286): the shown night's source apart from
/// the sources of the nights before it, which form its baseline. Each night uses the first source in the overnight
/// vitals order that has HRV for it, so the baseline can mix sources; nights without a reading are counted as gaps,
/// never as measurements.
public nonisolated struct HRVSourceSummary: Equatable, Sendable {
    public struct Share: Equatable, Sendable {
        public let source: NightSource
        public let nights: Int
    }

    /// The shown night's source; nil when that night has no HRV.
    public let shown: NightSource?
    /// Sources of the nights before it, most nights first.
    public let baseline: [Share]
    /// Nights in the baseline window without HRV from any source.
    public let missingNights: Int
    /// Nights the baseline window covers.
    public let baselineNights: Int

    /// `nights` oldest first, the last being the shown night and the ones before it the baseline window. Nil when no
    /// night has a reading, or the source can't tell.
    public static func make(_ nights: [NightSource?]) -> HRVSourceSummary? {
        guard let shown = nights.last, nights.contains(where: { $0 != nil }) else { return nil }
        let before = nights.dropLast()
        var counts: [NightSource: Int] = [:]
        var order: [NightSource] = []
        for case let night? in before {
            if counts[night] == nil { order.append(night) }
            counts[night, default: 0] += 1
        }
        // Most nights first; a tie keeps the newest night's source first.
        let shares = order.reversed().map { Share(source: $0, nights: counts[$0]!) }
        return HRVSourceSummary(shown: shown, baseline: shares.enumerated().sorted {
            $0.element.nights != $1.element.nights ? $0.element.nights > $1.element.nights : $0.offset < $1.offset
        }.map(\.element), missingNights: before.count { $0 == nil }, baselineNights: before.count)
    }

    /// From nights ending today, oldest first: the card's night, today's or, while `showsPreviousNight`, the one
    /// before, and the `baselineNights` before it.
    public static func make(_ nights: [NightSource?], showsPreviousNight: Bool, baselineNights: Int) -> HRVSourceSummary? {
        make(Array(nights.dropLast(showsPreviousNight ? 1 : 0).suffix(baselineNights + 1)))
    }
}
