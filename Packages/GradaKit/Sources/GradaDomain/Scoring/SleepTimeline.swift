import Foundation

/// Turns the sleep samples apps wrote into sleeps that count each moment once (#339).
public nonisolated enum SleepTimeline {
    /// One recording per sleep, oldest first, and the app each came from. Of the apps that recorded the same sleep, the
    /// one with sleep stages wins, then the one with the most sleep. A nap stays a sleep of its own.
    public static func recordings(_ byApp: [String: [SleepPeriod]], calendar: Calendar) -> [(app: String, recording: SleepRecording)] {
        let all = byApp.flatMap { app, periods in
            SleepNight.separateSleeps(periods, start: \.start, end: \.end).compactMap { sleep -> (app: String, recording: SleepRecording)? in
                let periods = withoutOverlaps(sleep.items)
                guard periods.contains(where: { $0.stage != .awake }) else { return nil }
                return (app, SleepRecording(wakeDay: SleepNight.wakeDay(forEnd: sleep.span.end, calendar: calendar), periods: periods))
            }
        }
        let ranked = all.map { (item: $0, night: $0.recording.night) }.sorted { lhs, rhs in
            let stages = (!lhs.night.stages.isEmpty, !rhs.night.stages.isEmpty)
            if stages.0 != stages.1 { return stages.0 }
            if lhs.night.asleep != rhs.night.asleep { return lhs.night.asleep > rhs.night.asleep }
            return (lhs.item.app, lhs.item.recording.start) < (rhs.item.app, rhs.item.recording.start)
        }
        var kept: [(app: String, recording: SleepRecording)] = []
        for (item, _) in ranked where !kept.contains(where: {
            $0.recording.start < item.recording.end && item.recording.start < $0.recording.end
        }) { kept.append(item) }
        return kept.sorted { $0.recording.start < $1.recording.start }
    }

    /// The night out of the sleeps that count toward one day: the longest.
    public static func night(_ sleeps: [SleepRecording]) -> SleepRecording? {
        sleeps.max { ($0.end.timeIntervalSince($0.start), $1.start) < ($1.end.timeIntervalSince($1.start), $0.start) }
    }

    /// `periods` with each moment in one period. Where several overlap, one with a stage beats one without, then the
    /// shorter, as it says more about that moment; neighbours of the same stage are joined only if they were one period.
    public static func withoutOverlaps(_ periods: [SleepPeriod]) -> [SleepPeriod] {
        let sorted = periods.filter { $0.end > $0.start }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        guard zip(sorted, sorted.dropFirst()).contains(where: { $0.end > $1.start }) else { return sorted }
        let ranked = sorted.sorted { lhs, rhs in
            if (lhs.stage == nil) != (rhs.stage == nil) { return lhs.stage != nil }
            let durations = (lhs.end.timeIntervalSince(lhs.start), rhs.end.timeIntervalSince(rhs.start))
            if durations.0 != durations.1 { return durations.0 < durations.1 }
            return (lhs.start, lhs.stage?.rawValue ?? "") < (rhs.start, rhs.stage?.rawValue ?? "")
        }
        let times = Set(sorted.flatMap { [$0.start, $0.end] }).sorted()
        var result: [(owner: Int, period: SleepPeriod)] = []
        for (start, end) in zip(times, times.dropFirst()) {
            guard let owner = ranked.firstIndex(where: { $0.start <= start && $0.end >= end }) else { continue }
            if let last = result.last, last.owner == owner, last.period.end == start {
                result[result.count - 1].period = SleepPeriod(start: last.period.start, end: end, stage: last.period.stage)
            } else {
                result.append((owner, SleepPeriod(start: start, end: end, stage: ranked[owner].stage)))
            }
        }
        return result.map(\.period)
    }
}
