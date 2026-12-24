import Foundation
import GradaData
import GradaDomain
import GradaPresentation
import os

/// What follows new health data, in order: learning goals calibrate, due weekly reviews are saved, then the morning
/// report and the widgets update. Owned here rather than by a screen, so an import that iOS runs in the background,
/// with no screen, reviews goals before it publishes them (#311).
final class HealthRefresh: HealthRefreshing {
    /// Nil in sample-data mode, where there is nothing to import.
    let importer: HealthImporter?
    private let goals: GoalStore
    private let source: HealthDataSource
    private let onPublish: () async -> Void
    /// The day learning goals were last checked without an import asking for it.
    private var calibratedDay: Date?
    /// The newest publish pass, kept so the next one starts after it: two at once could send the same report twice.
    private var lastPass: Task<Void, Never>?
    /// The pass that hasn't started yet, which every call until it does shares.
    private var pendingPass: Task<Void, Never>?
    private let logger = Logger(subsystem: "Grada", category: "Goals")

    /// `onPublish` updates whatever shows goals and health data outside the screens: the morning report and widgets.
    init(importer: HealthImporter?, goals: GoalStore, source: HealthDataSource, onPublish: @escaping () async -> Void = {}) {
        self.importer = importer
        self.goals = goals
        self.source = source
        self.onPublish = onPublish
        // The importer calls the first hook after a save, then the second, so goals are settled before they publish.
        importer?.onHealthDataChange = { [weak self] in await self?.healthDataChanged() }
        importer?.publishUpdates = { [weak self] in await self?.publish() }
    }

    /// Imports recent days, then reviews goals. Screens reload through the importer's revision and goal changes.
    func refresh(_ reason: RecentImportReason) async {
        // Let late measurements arrive before closing the previous week's review.
        await importer?.importRecent(reason)
        await reviewGoals()
    }

    /// For moments with no new data: a refresh that found nothing, or midnight, when an existing observation can
    /// become a completed day or week.
    func reviewGoals() async {
        let day = Calendar.current.startOfDay(for: .now)
        if calibratedDay != day {
            do {
                if try await goals.recalibrateIfNeeded() { await publish() }
                calibratedDay = day
            } catch {
                logger.error("Calibrating goals failed: \(error.localizedDescription)")
            }
        }
        await adjustGoals()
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

    /// The importer publishes right after this, so nothing here does.
    private func healthDataChanged() async {
        do { try await goals.recalibrateIfNeeded() } catch {
            logger.error("Calibrating goals failed: \(error.localizedDescription)")
        }
        await adjustGoals()
    }

    private func adjustGoals() async {
        do {
            try await goals.adjustIfNeeded { [source] in
                try await SnapshotBuilder(source: source).shouldHoldGoalIncreases()
            }
        } catch {
            logger.error("Adjusting goals failed: \(error.localizedDescription)")
        }
    }
}
