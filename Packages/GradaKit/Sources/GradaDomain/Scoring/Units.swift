import Foundation

/// Display units that follow the region: metric, or miles and Fahrenheit in the US. Builders keep their own
/// `usesMetric` so tests can pick either.
public nonisolated enum Units {
    public static var usesMetric: Bool { Locale.current.measurementSystem != .us }

    /// Kilometers, or miles in the US.
    public static func distance(_ kilometers: Double, usesMetric: Bool) -> Double {
        usesMetric ? kilometers : kilometers * 0.621_371
    }

    /// Celsius, or Fahrenheit in the US.
    public static func temperature(_ celsius: Double, usesMetric: Bool) -> Double {
        usesMetric ? celsius : celsius * 1.8 + 32
    }
}
