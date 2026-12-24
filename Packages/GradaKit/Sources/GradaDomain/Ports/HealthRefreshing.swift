import Foundation

/// What Home asks of the refresh that runs outside the screens: importing recent days, and the goal reviews that follow.
@MainActor
public protocol HealthRefreshing: AnyObject {
    /// Imports recent days, then reviews goals, whatever the hour. If another import still runs, it returns and the
    /// review follows once that ends.
    func refresh(_ reason: RecentImportReason) async
    /// For moments with no new data, such as midnight, when a day or week completes. On the first day of the week,
    /// weekly reviews wait until every source was read since noon, for the last day's data. They wait for running
    /// imports too.
    func reviewGoals() async
}

/// For previews and tests: nothing to import, and no goals to review.
@MainActor
public final class NoHealthRefresh: HealthRefreshing {
    public init() {}

    public func refresh(_ reason: RecentImportReason) async {}
    public func reviewGoals() async {}
}
