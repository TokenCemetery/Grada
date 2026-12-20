import Foundation

/// Where the overnight HRV behind Health Status and Recovery came from (#286): the shown night's source apart from
/// the sources of the nights before it, which form its baseline. Each night uses the first source in the overnight
/// vitals order that has HRV for it, so the baseline can mix sources; nights without a reading are counted as gaps,
/// never as measurements.
nonisolated struct HRVSourceSummary: Equatable {
    struct Share: Equatable {
        let source: NightSource
        let nights: Int
    }

    /// The shown night's source; nil when that night has no HRV.
    let shown: NightSource?
    /// Sources of the nights before it, most nights first.
    let baseline: [Share]
    /// Nights in the baseline window without HRV from any source.
    let missingNights: Int
    /// Nights the baseline window covers.
    let baselineNights: Int

    /// `nights` oldest first, the last being the shown night and the ones before it the baseline window. Nil when no
    /// night has a reading, or the source can't tell.
    static func make(_ nights: [NightSource?]) -> HRVSourceSummary? {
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
    static func make(_ nights: [NightSource?], showsPreviousNight: Bool, baselineNights: Int) -> HRVSourceSummary? {
        make(Array(nights.dropLast(showsPreviousNight ? 1 : 0).suffix(baselineNights + 1)))
    }

    /// "Apple Watch · Apple Health": the origins as stored, then the connection's name, from `names` by ID.
    static func label(_ source: NightSource, names: [String: String]) -> String {
        let connection = names[source.connection] ?? source.connection
        let origins = source.origins.filter { $0 != connection }
        return origins.isEmpty ? connection : (origins + [connection]).joined(separator: " · ")
    }
}
