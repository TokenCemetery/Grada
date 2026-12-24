import Foundation
import GradaData
import GradaDomain
import os

/// What follows an import, in order: learning goals calibrate, due weekly reviews are saved, then the morning report and
/// the widgets update. Owned here rather than by a screen, so an import that iOS runs in the background, with no screen,
/// reviews goals before it publishes them (#311). A review is final, so it waits until no import runs or is certain to
/// follow (#329), and starts over if one brings data while it reads (#333). On the first day of a week it also waits until
/// every source was read since noon, unless the user refreshes: the last day's data may still be on its way (#327, #334).
final class HealthRefresh: HealthRefreshing {
    /// Nil in sample-data mode, where there is nothing to import.
    let importer: HealthImporter?
    private let goals: GoalStore
    private let source: HealthDataSource
    private let onPublish: () async -> Void
    /// The time that decides whether weekly reviews wait, shared with the importer. Tests set it.
    private let now: () -> Date
    /// The review asked for and not run yet, because imports are left. The last one to finish runs it.
    private var askedReview: ReviewRequest?
    /// The day learning goals were last checked without an import asking for it.
    private var calibratedDay: Date?
    /// The newest publish pass, kept so the next one starts after it: two at once could send the same report twice.
    private var lastPass: Task<Void, Never>?
    /// The pass that hasn't started yet, which every call until it does shares.
    private var pendingPass: Task<Void, Never>?
    private let logger = Logger(subsystem: "Grada", category: "Goals")

    /// Ordered by how much the caller insists.
    private enum ReviewRequest: Comparable {
        /// Dropped while `waitsForLateData`; a later import or midnight asks again.
        case notBeforeNoon
        /// The user refreshed.
        case atAnyHour
    }

    /// `onPublish` updates whatever shows goals and health data outside the screens: the morning report and widgets.
    init(importer: HealthImporter?, goals: GoalStore, source: HealthDataSource, onPublish: @escaping () async -> Void = {},
         now: @escaping () -> Date = { .now }) {
        self.importer = importer
        self.goals = goals
        self.source = source
        self.onPublish = onPublish
        self.now = now
        importer?.now = now
        importer?.onImportFinished = { [weak self] in await self?.importFinished($0) }
    }

    /// Imports recent days, then reviews goals, whatever the hour. While other imports are left, such as a long history
    /// import, it returns without waiting for them, and the last one reviews. Screens reload through the importer's
    /// revision and goal changes.
    func refresh(_ reason: RecentImportReason) async {
        // Asked before the import, so its report reviews once late measurements are in, and publishes both together.
        askForReview(.atAnyHour)
        await importer?.importRecent(reason)
        await settleGoals()
    }

    /// For midnight, when an existing observation can become a completed day or week without new data.
    func reviewGoals() async {
        askForReview(.notBeforeNoon)
        await settleGoals()
    }

    /// Runs inside the import that reports, so it mustn't wait for one.
    private func importFinished(_ report: ImportReport) async {
        let before = goals.history
        if report.storedDataChanged { await calibrate() }
        // Also when nothing changed: a review held until noon has no other import to wait for (#330).
        if report.storedDataChanged || report.readRecentDays { askForReview(.notBeforeNoon) }
        await runAskedReview()
        if report.storedDataChanged || report.shownDataChanged || goals.history != before { await publish() }
    }

    /// Settles goals without an import to report.
    private func settleGoals() async {
        let before = goals.history
        await calibrateDaily()
        await runAskedReview()
        if goals.history != before { await publish() }
    }

    /// Calibrates learning goals once a day, also when no import found anything new.
    private func calibrateDaily() async {
        let day = Calendar.current.startOfDay(for: .now)
        if calibratedDay != day, await calibrate() { calibratedDay = day }
    }

    /// Returns false if it failed.
    @discardableResult
    private func calibrate() async -> Bool {
        do {
            try await goals.recalibrateIfNeeded()
            return true
        } catch {
            logger.error("Calibrating goals failed: \(error.localizedDescription)")
            return false
        }
    }

    private func askForReview(_ request: ReviewRequest) {
        askedReview = max(askedReview ?? request, request)
    }

    private func runAskedReview() async {
        while let request = askedReview, importer?.hasImportsLeft != true {
            askedReview = nil
            guard request == .atAnyHour || !waitsForLateData else { return }
            // An import that still runs then does it. One that has ended may be the last for long, so go again.
            if await !adjustGoals() { askForReview(request) }
        }
    }

    /// Updates the morning report and the widgets after health data or goals changed, one pass at a time. Returns once
    /// a pass that started after the call has ended: a pass already running may have read older goals and data (#322).
    func publish() async {
        // A task of its own, so a cancelled caller doesn't stop a pass that others wait for.
        let pass = pendingPass ?? Task { [lastPass] in
            await lastPass?.value
            // From here on goals and data are being read, so later calls need another pass.
            pendingPass = nil
            // The first import runs before the user accepts their starting goals.
            guard !goals.history.isEmpty else { return }
            await onPublish()
        }
        pendingPass = pass
        lastPass = pass
        await pass.value
    }

    /// On the first day of the week, whether the week's last day may be incomplete: a watch may not have synced it before
    /// noon (#327), and a source may have been skipped or failed since (#334). A source that keeps failing holds reviews
    /// for that day only.
    private var waitsForLateData: Bool {
        let calendar = Calendar.current
        let now = now()
        let today = calendar.startOfDay(for: now)
        guard today == Goals.weekStart(on: now, calendar: calendar),
              let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today) else { return false }
        return now < noon || importer?.hasReadEverySource(since: noon) == false
    }

    /// Returns false if an import started or brought data meanwhile, so the review has to run again.
    private func adjustGoals() async -> Bool {
        let revision = importer?.revision
        let isCurrent = { [importer] in importer?.revision == revision && importer?.hasImportsLeft != true }
        do {
            try await goals.adjustIfNeeded(isCurrent: isCurrent()) { [source, goals] in
                // The goals Training Readiness uses, read here so an edit made while the review loads counts (#326).
                try await DailyScores(source: source, now: .now, goals: goals.history).shouldHoldGoalIncreases()
            }
            return true
        } catch {
            // Also after a failed read: the import may have made it fail, and the request mustn't get lost.
            guard isCurrent() else { return false }
            logger.error("Adjusting goals failed: \(error.localizedDescription)")
            return true
        }
    }
}
