import Foundation
import GradaDomain

/// One Overall Status circle or My Day ring, read from the metric's own card so they never disagree (#300).
public nonisolated struct StatusCircle: Equatable, Sendable {
    public enum Center: Equatable, Sendable {
        case text(String)
        /// Still learning; `progress` is days so far of days needed, e.g. 4/7, when it's known.
        case learning(progress: String?)
    }

    public let center: Center
    /// The value as a share of a full ring; load can pass 1. Nil without a value.
    public var progress: Double?
    /// How much of a single lap is drawn, 0–1; nil leaves the track empty.
    public var fill: Double? { progress.map { min(max($0, 0), 1) } }
    /// Colors My Day's value. Nil keeps it neutral.
    public var rating: DayRating?
    /// The value beside the metric's name in My Day, or why there's none.
    public let legend: String
    /// A full sentence for VoiceOver, after the metric's name.
    public let spoken: String

    public init(kind: CardKind, snapshot: CardSnapshot) {
        guard let value = snapshot.value else {
            center = .text("–")
            legend = String(localized: "No data", bundle: .module)
            spoken = String(localized: "No data yet", bundle: .module)
            return
        }
        let explained = [value, snapshot.comparison].compactMap { $0 }.joined(separator: ", ")
        switch kind {
        case .strain:
            switch snapshot.dayShare {
            case .share(let share, _)?:
                center = .text(Self.percent(share))
                legend = Self.percent(share)
                // Not rated: more than an average day isn't better.
                progress = share
            case .learning(let days)?:
                let isCounting = days < Strain.minimumShareDays
                center = .learning(progress: isCounting ? "\(days)/\(Strain.minimumShareDays)" : nil)
                legend = isCounting ? String(localized: "\(days) of \(Strain.minimumShareDays) days", bundle: .module, comment: "My Day: days with heart rate so far of those the average needs")
                    : String(localized: "Learning", bundle: .module)
            case nil:
                center = .text("–")
                legend = String(localized: "Set up", bundle: .module, comment: "My Day: load needs an age or max heart rate first")
            }
            spoken = snapshot.dayShare?.text ?? explained
        default:
            // Resources and Sleep Score count from 0 to 100. Otherwise Resources is "Calibrating", and Sleep Score has a
            // night without stages, which waiting won't change.
            if let number = Double(value) {
                center = .text(value + snapshot.unit)
                legend = value + snapshot.unit
                progress = number / 100
                rating = snapshot.rating
                spoken = [value + snapshot.unit, snapshot.comparison].compactMap { $0 }.joined(separator: ", ")
            } else {
                center = kind == .sleepScore ? .text("–") : .learning(progress: nil)
                legend = value
                spoken = explained
            }
        }
    }

    /// Without the space some languages put before %, like the Resources value beside it.
    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
}

nonisolated extension Strain.DayShare {
    public var text: String {
        switch self {
        case .share(let share, let days):
            let percent = share.formatted(.percent.precision(.fractionLength(0)))
            return days >= Strain.minimumChronicDays
                ? String(localized: "\(percent) of your average day", bundle: .module, comment: "Today's training load; the argument is a percentage, e.g. 64%")
                : String(localized: "\(percent) of your average so far", bundle: .module, comment: "Today's training load while the average rests on few days; the argument is a percentage, e.g. 64%")
        case .learning(let days):
            return days < Strain.minimumShareDays
                ? String(localized: "Learning your average: \(days) of \(Strain.minimumShareDays) days", bundle: .module)
                : String(localized: "Learning your average", bundle: .module)
        }
    }

    /// What the average rests on, for the detail screen.
    public var basis: String {
        switch self {
        case .share(_, let days):
            String(localized: "Days with heart rate in the average: \(days) of the \(Strain.chronicDays) before this one. Above 100% means more than usual, not better.", bundle: .module)
        case .learning:
            String(localized: "The average needs \(Strain.minimumShareDays) days with heart rate among the \(Strain.chronicDays) before this one.", bundle: .module)
        }
    }
}
