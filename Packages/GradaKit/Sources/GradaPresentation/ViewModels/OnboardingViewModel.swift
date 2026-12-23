import Foundation
import GradaDomain
import Observation
import os

/// First-launch setup: which step shows, asking for Apple Health access, the calibration import, and saving the
/// starting goals and cards.
@Observable
public final class OnboardingViewModel {
    public enum Step: Hashable { case welcome, healthAccess, calibration, cards }

    /// How calibration ended, for the line above the goals.
    public enum Outcome: Equatable {
        /// The import of these sources stopped, in alphabetical order.
        case importStopped([String])
        /// Not every goal could be worked out.
        case goalsNotRead
        case noData
        case ready
    }

    /// What `saveCards` did.
    public enum SavedCards: Equatable {
        /// The persona's cards were saved; these go above them.
        case seeded(TopCards)
        /// Cards were stored already, and stay.
        case kept
    }

    public let first: Step
    public var path: [Step] = []
    /// Shows the alert that setup couldn't be saved.
    public var saveFailed = false

    public private(set) var accessCheck: HealthAccessCheck?
    public private(set) var isCheckingAccess = false

    /// Loading until the import has ended and the goals are read.
    private(set) var calibration: LoadState<[GoalMetric: GoalCalibration]> = .loading
    /// The goals to show and save. After a failed read, those that could be worked out.
    public private(set) var goals: [GoalMetric: GoalCalibration] = [:]
    private var importResult: CalibrationImportResult?
    /// Counts retries of the calibration; the step calibrates again for each.
    public private(set) var attempt = 0

    /// True until checked, as most people reach the cards step with a watch's data.
    private var hasSummaryData = true

    /// Sources whose permission request failed; nil when setup starts at calibration, which then asks itself.
    @ObservationIgnored private var authorizationFailures: Set<String>?
    private let source: HealthDataSource
    private let goalStore: any GoalsStore
    private let home: any HomeCardsStore
    private let imports: any HealthImports
    private let startCalibration: () -> Void
    private let logger = Logger(subsystem: "Grada", category: "OnboardingViewModel")

    /// `startCalibration` is called once Apple Health has been asked for access.
    public init(first: Step, source: HealthDataSource, goals: any GoalsStore, home: any HomeCardsStore, imports: any HealthImports,
         startCalibration: @escaping () -> Void) {
        self.first = first
        self.source = source
        goalStore = goals
        self.home = home
        self.imports = imports
        self.startCalibration = startCalibration
    }

    /// A second tap while the first push is still animating doesn't push the step again.
    private func push(_ step: Step) {
        guard path.last != step else { return }
        switch step {
        case .healthAccess:
            accessCheck = nil
        case .calibration:
            // Reached again after going back, calibration starts over.
            (calibration, goals, importResult, attempt) = (.loading, [:], nil, 0)
        case .welcome, .cards:
            break
        }
        path.append(step)
    }

    // MARK: - Welcome and Apple Health access

    public func finishWelcome() { push(.healthAccess) }

    /// Brings up the Apple Health sheet, then goes on if something is readable (#295).
    public func checkAccess() async {
        guard !isCheckingAccess else { return }
        isCheckingAccess = true
        let result = await imports.checkHealthAccess()
        accessCheck = result
        isCheckingAccess = false
        if result.canRead { finishAccess(result) }
    }

    public func continueWithoutData() {
        if let accessCheck { finishAccess(accessCheck) }
    }

    private func finishAccess(_ check: HealthAccessCheck) {
        authorizationFailures = check.failures
        startCalibration()
        push(.calibration)
    }

    // MARK: - Calibration

    /// Nil until the import has ended and the goals are read.
    public var outcome: Outcome? {
        guard let importResult else { return nil }
        if !importResult.failedSources.isEmpty { return .importStopped(importResult.failedSources.sorted()) }
        if calibration.isFailed { return .goalsNotRead }
        if !importResult.foundData, goals.values.allSatisfy({ $0.observationCount == 0 }) { return .noData }
        return .ready
    }

    public var canRetryCalibration: Bool {
        switch outcome {
        case .importStopped, .goalsNotRead: true
        case .noData, .ready, nil: false
        }
    }

    /// How far the history import is, and whose history it is; nil while that isn't known.
    public var historyImport: (source: String, progress: Double)? {
        guard imports.hasHistoryTotal, let progress = imports.historyProgress, progress < 1,
              let source = imports.historySource else { return nil }
        return (source, progress)
    }

    /// Imports, then works out the starting goals. Does nothing once done, as when coming back from the cards step.
    public func calibrate() async {
        guard importResult == nil else { return }
        let imported = await imports.importForCalibration(afterAuthorization: attempt == 0 ? authorizationFailures : nil)
        guard !Task.isCancelled else { return }
#if DEBUG
        // Sample data has nothing to import, so UI tests ask for time to see this state.
        if ProcessInfo.processInfo.arguments.contains("-SlowCalibration") { try? await Task.sleep(for: .seconds(5)) }
#endif
        var available: [GoalMetric: GoalCalibration] = [:]
        let state = await LoadState.reading("starting goals", logger: logger) {
            do { return try await goalStore.calibration() }
            catch let error as GoalCalibrationReadError {
                available = error.partial
                throw error
            }
        }
        guard let state, !Task.isCancelled else { return }
        goals = state.value ?? goals.merging(available) { _, new in new }
        calibration = state
        importResult = imported
    }

    public func retryCalibration() {
        importResult = nil
        calibration = .loading
        attempt += 1
    }

    /// Saves the goals shown, then goes on to the cards if they're still to be chosen.
    public func acceptGoals(choosesCards: Bool) {
        do {
            try goalStore.finishCalibration(goals)
            if choosesCards { push(.cards) }
            Task { await imports.startBackgroundUpdates() }
        } catch {
            logger.error("Saving starting goals failed: \(error.localizedDescription)")
            saveFailed = true
        }
    }

    // MARK: - Cards

    public func checkSummaryData() async {
        hasSummaryData = await TopCards.hasSummaryData(source)
    }

    public func topCards(for persona: CardPersona) -> TopCards {
        persona.topCards(hasSummaryData: hasSummaryData)
    }

    /// Nil when saving failed. Cards restored while setup was running count as chosen.
    public func saveCards(_ persona: CardPersona) -> SavedCards? {
        do {
            if try home.hasSavedCards() { return .kept }
            try home.seed(persona)
            return .seeded(topCards(for: persona))
        } catch {
            logger.error("Saving starting cards failed: \(error.localizedDescription)")
            saveFailed = true
            return nil
        }
    }
}
