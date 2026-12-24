import Foundation
import GradaDomain

/// Kilometers, or miles in the US. Swims are measured in meters per 100 m (yards per 100 yd in the US),
/// rides by speed.
public nonisolated struct DistanceUnits: Sendable {
    /// The workout's SF Symbol, which names the sport in any language; stored names follow the import's language.
    let symbol: String
    var isUS = !Units.usesMetric

    public init(symbol: String, isUS: Bool = !Units.usesMetric) {
        self.symbol = symbol
        self.isUS = isUS
    }

    private var isSwim: Bool { symbol == "figure.pool.swim" }

    /// One split, and the length pace is given for.
    public var splitMeters: Double {
        isSwim ? (isUS ? 91.44 : 100) : (isUS ? 1_609.344 : 1_000)
    }
    public var splitName: String { isSwim
            ? (isUS ? String(localized: "100 yd", bundle: .module, comment: "Split length: 100 yards") : String(localized: "100 m", bundle: .module, comment: "Split length: 100 meters"))
            : (isUS ? String(localized: "Mile", bundle: .module, comment: "Split length: one mile") : String(localized: "Km", bundle: .module, comment: "Split length: one kilometer")) }
    private var paceName: String { isSwim
            ? (isUS ? String(localized: "100yd", bundle: .module, comment: "Pace unit: per 100 yards") : String(localized: "100m", bundle: .module, comment: "Pace unit: per 100 meters"))
            : (isUS ? String(localized: "mi", bundle: .module, comment: "Unit: miles") : String(localized: "km", bundle: .module, comment: "Unit: kilometers")) }

    public func distance(_ value: Double) -> String {
        if isSwim {
            return isUS
                ? String(localized: "\(Int((value / 0.9144).rounded())) yd", bundle: .module, comment: "Distance in yards")
                : String(localized: "\(Int(value.rounded())) m", bundle: .module, comment: "Distance in meters")
        }
        let miles = (value / splitMeters).formatted(.number.precision(.fractionLength(2)))
        return isUS
            ? String(localized: "\(miles) mi", bundle: .module, comment: "Distance in miles")
            : String(localized: "\(miles) km", bundle: .module, comment: "Distance in kilometers")
    }

    public func paceOrSpeed(meters value: Double, seconds: TimeInterval) -> (label: String, value: String) {
        if symbol == "figure.outdoor.cycle" {
            let speed = value / splitMeters / (seconds / 3600)
            let formatted = speed.formatted(.number.precision(.fractionLength(1)))
            return (String(localized: "Avg Speed", bundle: .module),
                    isUS ? String(localized: "\(formatted) mph", bundle: .module, comment: "Speed in miles per hour")
                         : String(localized: "\(formatted) km/h", bundle: .module, comment: "Speed in kilometers per hour"))
        }
        return (String(localized: "Avg Pace", bundle: .module), String(localized: "\(pace(meters: value, seconds: seconds)) /\(paceName)", bundle: .module, comment: "Pace: time per distance unit, e.g. 5:00 /km"))
    }

    /// Time per split length.
    public func pace(meters value: Double, seconds: TimeInterval) -> String {
        Self.clock(seconds / (value / splitMeters))
    }

    public func elevation(_ value: Double) -> String {
        isUS
            ? String(localized: "\(Int((value * 3.280_84).rounded())) ft", bundle: .module, comment: "Elevation in feet")
            : String(localized: "\(Int(value.rounded())) m", bundle: .module, comment: "Elevation in meters")
    }

    /// "5:42" or "1:02:10".
    public static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "–" }
        let total = Int(seconds.rounded())
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
