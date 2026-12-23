#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Sample data in the simulator's Apple Health, for Settings › Simulator Data. Injected as
/// `EnvironmentValues.healthSeeder`.
@MainActor
public protocol HealthSeeding: AnyObject {
    /// Adds `days` days of data ending today. `progress` gets 0...1.
    func seed(days: Int, progress: (Double) -> Void) async throws
    /// Deletes only what this app wrote; data from other sources is untouched.
    func removeSampleData() async throws
}
#endif
