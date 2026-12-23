import Foundation
import GradaDomain

/// Kilometers, or miles in the US. Swims are measured in meters per 100 m (yards per 100 yd in the US),
/// rides by speed.
struct DistanceUnits {
    /// The workout's SF Symbol, which names the sport in any language; stored names follow the import's language.
    let symbol: String
    var isUS = !Units.usesMetric
    private var isSwim: Bool { symbol == "figure.pool.swim" }

    /// One split, and the length pace is given for.
    var splitMeters: Double {
        isSwim ? (isUS ? 91.44 : 100) : (isUS ? 1_609.344 : 1_000)
    }
    var splitName: String { isSwim
            ? (isUS ? String(localized: "100 yd", comment: "Split length: 100 yards") : String(localized: "100 m", comment: "Split length: 100 meters"))
            : (isUS ? String(localized: "Mile", comment: "Split length: one mile") : String(localized: "Km", comment: "Split length: one kilometer")) }
    private var paceName: String { isSwim
            ? (isUS ? String(localized: "100yd", comment: "Pace unit: per 100 yards") : String(localized: "100m", comment: "Pace unit: per 100 meters"))
            : (isUS ? String(localized: "mi", comment: "Unit: miles") : String(localized: "km", comment: "Unit: kilometers")) }

    func distance(_ value: Double) -> String {
        if isSwim {
            return isUS
                ? String(localized: "\(Int((value / 0.9144).rounded())) yd", comment: "Distance in yards")
                : String(localized: "\(Int(value.rounded())) m", comment: "Distance in meters")
        }
        let miles = (value / splitMeters).formatted(.number.precision(.fractionLength(2)))
        return isUS
            ? String(localized: "\(miles) mi", comment: "Distance in miles")
            : String(localized: "\(miles) km", comment: "Distance in kilometers")
    }

    func paceOrSpeed(meters value: Double, seconds: TimeInterval) -> (label: String, value: String) {
        if symbol == "figure.outdoor.cycle" {
            let speed = value / splitMeters / (seconds / 3600)
            let formatted = speed.formatted(.number.precision(.fractionLength(1)))
            return (String(localized: "Avg Speed"),
                    isUS ? String(localized: "\(formatted) mph", comment: "Speed in miles per hour")
                         : String(localized: "\(formatted) km/h", comment: "Speed in kilometers per hour"))
        }
        return (String(localized: "Avg Pace"), String(localized: "\(pace(meters: value, seconds: seconds)) /\(paceName)", comment: "Pace: time per distance unit, e.g. 5:00 /km"))
    }

    /// Time per split length.
    func pace(meters value: Double, seconds: TimeInterval) -> String {
        Self.clock(seconds / (value / splitMeters))
    }

    func elevation(_ value: Double) -> String {
        isUS
            ? String(localized: "\(Int((value * 3.280_84).rounded())) ft", comment: "Elevation in feet")
            : String(localized: "\(Int(value.rounded())) m", comment: "Elevation in meters")
    }

    /// "5:42" or "1:02:10".
    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "–" }
        let total = Int(seconds.rounded())
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
