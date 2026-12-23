import Foundation
import Observation
import os

/// Loads card snapshots from the health data source.
@Observable
final class HomeModel {
    private(set) var snapshots: [CardID: CardSnapshot] = [:]
    /// No day with any reading and no workout in the last year, as of the last reload; false until one has
    /// checked (#280).
    private(set) var hasNoData = false
    /// Nil in sample-data mode, where there is nothing to import.
    let importer: HealthImporter?

    private let source: HealthDataSource
    /// The longest history any card reads (VO₂ max), so one fetch of stored rows serves every card (#121).
    static let cardDays = 90
    private let logger = Logger(subsystem: "Grada", category: "HomeModel")
    /// The latest reload that asked for each card. Reloads overlap (imports, goals, the profile, pull to refresh),
    /// and one that started earlier, with older data or goals, can finish later (#168).
    @ObservationIgnored private var latestReload: [CardID: Int] = [:]
    @ObservationIgnored private var reloads = 0

    init(source: HealthDataSource, importer: HealthImporter? = nil) {
        self.source = source
        self.importer = importer
    }

    /// What Apple Health says about the user, for the read-only profile in Settings.
    func loadProfile() async -> HealthProfile {
        do { return try await HealthProfile.load(from: source) }
        catch {
            logger.error("Loading profile failed: \(error.localizedDescription)")
            return HealthProfile()
        }
    }

    /// Whether a source such as Apple Health provides age and sex, so what's entered in Settings › Profile isn't used.
    func sourcesProvideProfile() -> (age: Bool, sex: Bool) {
        source.providesProfile()
    }

    /// Whether Home has built its cards since launch. Home's first-load task runs again whenever its tab appears.
    @ObservationIgnored var didFirstLoad = false

    /// Rebuilds the cards from data already imported.
    func reload(_ cards: [CardID], goals: GoalHistory) async {
        reloads += 1
        let reload = reloads
        for card in cards { latestReload[card] = reload }
        var builder: SnapshotBuilder
        do { builder = SnapshotBuilder(source: try await source.withDaysLoaded(Self.cardDays)) }
        catch {
            // Each card then fetches for itself.
            logger.error("Loading stored days failed: \(error.localizedDescription)")
            builder = SnapshotBuilder(source: source)
        }
        builder.goals = goals
        await withTaskGroup(of: (CardID, Result<CardSnapshot, Error>).self) { group in
            for card in Set(cards) {
                group.addTask {
                    do { return (card, .success(try await builder.snapshot(for: card.kind, variant: card.variant))) }
                    catch { return (card, .failure(error)) }
                }
            }
            for await (card, result) in group where latestReload[card] == reload {
                switch result {
                case .success(let snapshot):
                    snapshots[card] = snapshot
                case .failure(let error):
                    // Keep the last good snapshot; the next refresh retries.
                    logger.error("Loading \(card.kind.rawValue) failed: \(error.localizedDescription)")
                }
            }
        }
        do {
            let empty = try await Self.isEmpty(source)
            // An older reload finishing late mustn't overwrite a newer answer.
            if reload == reloads { hasNoData = empty }
        } catch {
            logger.error("Checking for any data failed: \(error.localizedDescription)")
        }
    }

    /// Reloads Home's cards when the detail screen of `kind` worked out something else for `day` than Home shows.
    /// Live data such as heart rate can arrive without an import that reloads Home (#268), and the other cards read
    /// it too, so all of them reload. Does nothing while they agree, or for a past day.
    func reloadIfOutdated(_ kind: CardKind, shown snapshot: CardSnapshot, on day: Date, goals: GoalHistory) async {
        guard Calendar.current.isDateInToday(day) else { return }
        // Detail screens show the current variant; a 7-day card differs from it without being old. Day Intensity's
        // only card is saved as 7-day but shows the same as its detail screen.
        let card = CardID(kind: kind, variant: kind == .dayIntensity ? .week : .current)
        guard let onHome = snapshots[card], !onHome.showsSame(as: snapshot) else { return }
        await reload(Array(snapshots.keys), goals: goals)
    }

    /// Off the main thread, like the cards' reads. Empty until a usable reading is stored, a workout is, or the
    /// sources have heart rate or sleep from the last day, which is read live and not stored (#280). A live read
    /// that fails, with Health access denied or a source offline, has nothing to show, so it doesn't hide the guide.
    @concurrent nonisolated static func isEmpty(_ source: HealthDataSource, now: Date = .now) async throws -> Bool {
        guard try await !source.hasReadings(), try await source.workouts(days: 365).isEmpty else { return false }
        let lastDay = DateInterval(start: now.addingTimeInterval(-24 * 3600), end: now)
        guard (try? await source.heartRate(in: lastDay))?.isEmpty ?? true else { return false }
        return (try? await source.sleepPeriods(in: lastDay))?.isEmpty ?? true
    }
}
