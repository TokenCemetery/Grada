import Foundation
import os

/// Journal's reports by day, so stepping back to a day already seen is instant (#257). A past day's reports change
/// only with new Health data, goals or a new day, so they're kept until one of those changes; today's depend on the
/// time too, so they're always rebuilt. Stored rows are read once for the deepest day asked for, and serve every
/// later day and card, as on Home (#121).
final class ReportCache {
    /// What every kept report was built from; a change drops them all.
    struct Inputs: Equatable {
        let revision: Int
        let goals: GoalHistory
        let today: Date
    }

    private var inputs: Inputs?
    private var reports: [Date: [DailyReport.Kind: DailyReport]] = [:]
    /// The source with stored rows read, and how many days back from today they go. A task, so loads running at
    /// once share one read.
    private var loaded: (days: Int, source: Task<HealthDataSource, Never>)?
    private static let signposter = OSSignposter(subsystem: "Grada", category: "Reports")
    /// Reports built rather than kept, for tests.
    private(set) var builds = 0

    /// `kind`'s report for `day`. A report that fails to load comes back empty and isn't kept, so the next ask retries.
    func report(_ kind: DailyReport.Kind, day: Date, inputs: Inputs, source: HealthDataSource,
                calendar: Calendar) async -> DailyReport {
        if inputs != self.inputs { (self.inputs, reports, loaded) = (inputs, [:], nil) }
        let isToday = day == inputs.today
        if !isToday, let kept = reports[day]?[kind] { return kept }

        let state = Self.signposter.beginInterval("Report", "\(kind == .morning ? "morning" : "evening") \(day)")
        defer { Self.signposter.endInterval("Report", state) }
        let daysAgo = calendar.dateComponents([.day], from: day, to: inputs.today).day ?? 0
        let stored = await loadedSource(days: daysAgo + HomeModel.cardDays, base: source)
        var builder = SnapshotBuilder.forDay(day, source: stored, calendar: calendar)
        builder.goals = inputs.goals
        builds += 1
        guard let report = try? await DailyReport.load(kind, builder) else { return DailyReport(kind: kind) }
        // Not when cancelled: a card may have given up halfway. Nor when the inputs changed meanwhile.
        if !isToday, !Task.isCancelled, inputs == self.inputs { reports[day, default: [:]][kind] = report }
        return report
    }

    /// `base` with at least `days` days of stored rows read. Rows from further back serve shorter asks too, so a
    /// month more is read than asked for: stepping back a day at a time then reads once a month, not once a day.
    private func loadedSource(days: Int, base: HealthDataSource) async -> HealthDataSource {
        if let loaded, loaded.days >= days { return await loaded.source.value }
        let reading = days + 31
        let task = Task<HealthDataSource, Never> {
            // Without them, each card reads for itself.
            (try? await base.withDaysLoaded(reading)) ?? base
        }
        loaded = (reading, task)
        return await task.value
    }
}
