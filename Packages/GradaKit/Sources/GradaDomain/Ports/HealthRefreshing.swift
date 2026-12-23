import Foundation

/// What Home asks of the refresh that runs outside the screens: importing recent days, and the goal reviews that follow.
@MainActor
public protocol HealthRefreshing: AnyObject {
    /// Imports recent days, then reviews goals.
    func refresh(_ reason: RecentImportReason) async
    /// For moments with no new data, such as midnight, when a day or week completes.
    func reviewGoals() async
}

/// For previews and tests: nothing to import, and no goals to review.
@MainActor
public final class NoHealthRefresh: HealthRefreshing {
    public init() {}

    public func refresh(_ reason: RecentImportReason) async {}
    public func reviewGoals() async {}
}
