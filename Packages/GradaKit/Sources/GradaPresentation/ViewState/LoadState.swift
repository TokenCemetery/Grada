import Foundation
import os

/// A value a screen loads. A failed read has its own case, so it doesn't look like having no data (#313).
public nonisolated enum LoadState<Value> {
    case loading
    case loaded(Value)
    case failed

    public var value: Value? {
        if case .loaded(let value) = self { value } else { nil }
    }

    public var isFailed: Bool {
        if case .failed = self { true } else { false }
    }
}

extension LoadState: Sendable where Value: Sendable {}

extension LoadState {
    /// What `read` ended in, logging a failure as `name`. Nil when it was cancelled, which says nothing about the
    /// data: the caller keeps what it shows.
    static func reading(_ name: String, logger: Logger, _ read: () async throws -> Value) async -> LoadState? {
        do { return .loaded(try await read()) }
        catch {
            if error is CancellationError || Task.isCancelled { return nil }
            logger.error("Loading \(name) failed: \(error.localizedDescription)")
            return .failed
        }
    }
}
