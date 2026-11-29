import Foundation

/// Display units that follow the region: metric, or miles and Fahrenheit in the US. Builders keep their own
/// `usesMetric` so tests can pick either.
nonisolated enum Units {
    static var usesMetric: Bool { Locale.current.measurementSystem != .us }

    /// Kilometers, or miles in the US.
    static func distance(_ kilometers: Double, usesMetric: Bool) -> Double {
        usesMetric ? kilometers : kilometers * 0.621_371
    }

    static var miles: String { String(localized: "mi", comment: "Unit: miles") }

    /// Celsius, or Fahrenheit in the US.
    static func temperature(_ celsius: Double, usesMetric: Bool) -> Double {
        usesMetric ? celsius : celsius * 1.8 + 32
    }

    static func temperatureUnit(usesMetric: Bool) -> String {
        usesMetric ? "°C" : "°F"
    }
}
