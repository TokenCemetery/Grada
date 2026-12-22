import Foundation

/// One Overall Status circle or Day Progress ring, read from the metric's own card so they never disagree (#300).
nonisolated struct StatusCircle: Equatable {
    enum Center: Equatable {
        case text(String)
        /// Still learning; `progress` is days so far of days needed, e.g. 4/7, when it's known.
        case learning(progress: String?)
    }

    let center: Center
    /// The value as a share of a full ring; load can pass 1. Nil without a value.
    var progress: Double?
    /// How much of a single lap is drawn, 0–1; nil leaves the track empty.
    var fill: Double? { progress.map { min(max($0, 0), 1) } }
    /// Colors My Day's value and Overall Status's Vitals circle. Nil keeps the value neutral.
    var rating: DayRating?
    /// The value beside the metric's name in Day Progress, or why there's none.
    let legend: String
    /// A full sentence for VoiceOver, after the metric's name.
    let spoken: String

    init(kind: CardKind, snapshot: CardSnapshot) {
        guard let value = snapshot.value else {
            center = .text("–")
            legend = String(localized: "No data")
            spoken = String(localized: "No data yet")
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
                legend = isCounting ? String(localized: "\(days) of \(Strain.minimumShareDays) days", comment: "My Day: days with heart rate so far of those the average needs")
                    : String(localized: "Learning")
            case nil:
                center = .text("–")
                legend = String(localized: "Set up", comment: "My Day: load needs an age or max heart rate first")
            }
            spoken = snapshot.dayShare?.text ?? explained
        case .healthStatus:
            // The share in range of the vitals with a normal range: 3 of 4 is 75%. One without data, such as wrist
            // temperature on many watches, or still calibrating doesn't count, as on the Health Status card (#281).
            if let share = Self.shareInRange(snapshot.detail) {
                center = .text(Self.percent(share))
                legend = Self.percent(share)
                progress = share
                rating = snapshot.rating
            } else {
                center = .learning(progress: nil)
                legend = String(localized: "Calibrating")
            }
            spoken = explained
        default:
            // Resources and Sleep Score count from 0 to 100; anything else is "Calibrating".
            if let number = Double(value) {
                center = .text(value + snapshot.unit)
                legend = value + snapshot.unit
                progress = number / 100
                rating = snapshot.rating
                spoken = [value + snapshot.unit, snapshot.comparison].compactMap { $0 }.joined(separator: ", ")
            } else {
                center = .learning(progress: nil)
                legend = value
                spoken = explained
            }
        }
    }

    /// Nil when no vital has a normal range yet.
    private static func shareInRange(_ detail: CardSnapshot.Detail) -> Double? {
        guard case .vitals(let vitals) = detail else { return nil }
        let inRange = vitals.count { $0.state == .inRange }
        let evaluated = inRange + vitals.count { $0.state == .outOfRange }
        return evaluated > 0 ? Double(inRange) / Double(evaluated) : nil
    }

    /// Without the space some languages put before %, like the Resources value beside it.
    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
}

nonisolated extension Strain.DayShare {
    var text: String {
        switch self {
        case .share(let share, let days):
            let percent = share.formatted(.percent.precision(.fractionLength(0)))
            return days >= Strain.minimumChronicDays
                ? String(localized: "\(percent) of your average day", comment: "Today's training load; the argument is a percentage, e.g. 64%")
                : String(localized: "\(percent) of your average so far", comment: "Today's training load while the average rests on few days; the argument is a percentage, e.g. 64%")
        case .learning(let days):
            return days < Strain.minimumShareDays
                ? String(localized: "Learning your average: \(days) of \(Strain.minimumShareDays) days")
                : String(localized: "Learning your average")
        }
    }

    /// What the average rests on, for the detail screen.
    var basis: String {
        switch self {
        case .share(_, let days):
            String(localized: "Days with heart rate in the average: \(days) of the \(Strain.chronicDays) before this one. Above 100% means more than usual, not better.")
        case .learning:
            String(localized: "The average needs \(Strain.minimumShareDays) days with heart rate among the \(Strain.chronicDays) before this one.")
        }
    }
}
