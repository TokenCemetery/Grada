import Foundation
import Observation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Grada
@testable import GradaData
@testable import GradaDomain
@testable import GradaUI

/// The stores screens read in place of `@Query`: each write shows at once, and so does a save made elsewhere.
@MainActor
struct StoreTests {
    private let container: ModelContainer
    private let today = Calendar.current.startOfDay(for: .now)
    private let steps = CardID(kind: .steps)
    private let recovery = CardID(kind: .recovery, variant: .week)
    private let sleep = CardID(kind: .sleepScore)

    init() throws {
        container = try ModelStores.makeInMemoryContainer()
    }

    /// Changes made elsewhere arrive on a later turn of the main queue.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
        return condition()
    }

    /// Whether `write` tells a view that read `value` in its body to draw again.
    private func notifies<T>(reading value: () -> T, when write: () throws -> Void) rethrows -> Bool {
        let notified = Flag()
        withObservationTracking { _ = value() } onChange: { notified.isSet = true }
        try write()
        return notified.isSet
    }

    private nonisolated final class Flag: @unchecked Sendable { var isSet = false }

    private func goal(_ value: Double) -> GoalChange {
        GoalChange(GoalEntry(metric: .steps, value: value, effectiveFrom: today, reason: .edit))
    }

    // MARK: Goals

    @Test func goalWritesShowInHistory() throws {
        let store = GoalStore(container: container, source: SampleDataSource())
        #expect(store.history.isEmpty)
        #expect(try notifies(reading: { store.history }) { try store.edit(.steps, to: 8_000) })
        #expect(store.history.value(.steps, on: today) == 8_000)
        try store.start(with: [.steps: 9_000], reason: .preset)
        #expect(store.history.value(.steps, on: today) == 9_000)
        try store.finishCalibration([.floors: .starting(.floors)])
        #expect(store.history.entries.count == 1)
    }

    @Test func goalsSavedByAnotherContextShowInHistory() async throws {
        let store = GoalStore(container: container, source: SampleDataSource())
        let other = ModelContext(container)
        let change = goal(7_000)
        other.insert(change)
        try other.save()
        #expect(await eventually { store.history.value(.steps, on: today) == 7_000 })
        change.value = 7_500
        try other.save()
        #expect(await eventually { store.history.value(.steps, on: today) == 7_500 })
        other.delete(change)
        try other.save()
        #expect(await eventually { store.history.isEmpty })
    }

    // MARK: Home

    @Test func homeWritesShowInCards() throws {
        let store = HomeStore(container: container)
        #expect(store.isEmpty)
        #expect(try store.hasSavedCards() == false)
        let persona = CardPersona.allCases[0]
        #expect(try notifies(reading: { store.isEmpty }) { try store.seed(persona) })
        #expect(store.cards == persona.cards)
        #expect(try store.hasSavedCards())
        store.delete(persona.cards)
        #expect(store.cards.isEmpty)
        #expect(store.isEmpty)

        #expect(notifies(reading: { store.cards }) { store.add(steps) })
        store.add(recovery)
        store.add(sleep)
        #expect(store.cards == [steps, recovery, sleep])
        store.reorder([sleep, steps, recovery])
        #expect(store.cards == [sleep, steps, recovery])
        store.delete([steps])
        #expect(store.cards == [sleep, recovery])
        store.add(steps)
        #expect(store.cards == [sleep, recovery, steps])
        try container.mainContext.save()
        #expect(HomeStore(container: container).cards == [sleep, recovery, steps])
    }

    /// Cards this version doesn't know aren't shown, but stay stored and count as a chosen Home (#167).
    @Test func unknownCardsAreKeptOutOfCards() throws {
        container.mainContext.insert(HomeCard(kindRawValue: "fromANewerVersion", position: 5, variantRawValue: ""))
        try container.mainContext.save()
        let store = HomeStore(container: container)
        #expect(store.cards.isEmpty)
        #expect(!store.isEmpty)
        store.add(steps)
        store.add(recovery)
        store.reorder([recovery, steps])
        store.delete([steps])
        #expect(store.cards == [recovery])
        #expect(try container.mainContext.fetchCount(FetchDescriptor<HomeCard>()) == 2)
    }

    @Test func duplicateCardsAreRemovedKeepingTheFirst() throws {
        for (position, card) in [steps, recovery, steps].enumerated() {
            container.mainContext.insert(HomeCard(card, position: position))
        }
        try container.mainContext.save()
        let store = HomeStore(container: container)
        #expect(store.cards == [steps, recovery, steps])
        store.removeDuplicates()
        #expect(store.cards == [steps, recovery])
    }

    @Test func cardsSavedByAnotherContextShow() async throws {
        let store = HomeStore(container: container)
        store.add(steps)
        try container.mainContext.save()
        let other = ModelContext(container)
        let card = HomeCard(recovery, position: 1)
        other.insert(card)
        try other.save()
        #expect(await eventually { store.cards == [steps, recovery] })
        card.position = -1
        try other.save()
        #expect(await eventually { store.cards == [recovery, steps] })
        other.delete(card)
        try other.save()
        #expect(await eventually { store.cards == [steps] })
    }

    /// Only `seed` saves; the rest relies on the main context's autosave, with no `.modelContainer` in the scene.
    @Test func editsAreAutosaved() async throws {
        let store = HomeStore(container: container)
        store.add(steps)
        // Autosave runs on its own after some seconds, and at once when the app is left.
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
        #expect(await eventually {
            (try? ModelContext(container).fetchCount(FetchDescriptor<HomeCard>())) == 1
        })
    }

    // MARK: Journal

    @Test func journalWritesShowInEntries() {
        let store = JournalStore(container: container)
        #expect(notifies(reading: { store.entries(on: today) }) { store.toggle(.alcohol, on: today) })
        #expect(store.entries == [LoggedTag(dayKey: DayKey.make(today, calendar: .current), tag: .alcohol, amount: 1)])
        #expect(notifies(reading: { store.entries }) { store.setAmount(2, for: .alcohol, on: today) })
        #expect(store.entries(on: today)[.alcohol]?.amount == 2)
        store.toggle(.alcohol, on: today)
        #expect(store.entries.isEmpty)
    }

    @Test func entriesSavedByAnotherContextShow() async throws {
        let store = JournalStore(container: container)
        let other = ModelContext(container)
        let entry = JournalEntry(day: today, tag: .caffeine, amount: 1)
        other.insert(entry)
        try other.save()
        #expect(await eventually { store.entries(on: today)[.caffeine]?.amount == 1 })
        entry.amount = 3
        try other.save()
        #expect(await eventually { store.entries(on: today)[.caffeine]?.amount == 3 })
        other.delete(entry)
        try other.save()
        #expect(await eventually { store.entries.isEmpty })
    }

    // MARK: Through the environment

    /// Views read the stores as protocols from the environment; a write must still draw them again.
    @Test func viewsRedrawForWritesThroughTheProtocols() async throws {
        let goals = GoalStore(container: container, source: SampleDataSource())
        let home = HomeStore(container: container)
        let journal = JournalStore(container: container)
        let drawn = Drawn()
        let host = UIHostingController(rootView: StoreProbe(drawn: drawn)
            .environment(\.goals, goals).environment(\.homeCards, home).environment(\.journal, journal))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        #expect(await eventually { drawn.goal == .some(nil) && drawn.cards == [] && drawn.tags == 0 })
        try goals.edit(.steps, to: 8_000)
        #expect(await eventually { drawn.goal == 8_000 })
        home.add(steps)
        #expect(await eventually { drawn.cards == [steps] })
        journal.toggle(.alcohol, on: today)
        #expect(await eventually { drawn.tags == 1 })
    }

    /// What `StoreProbe`'s bodies last read, one view per store so no write draws another's.
    private final class Drawn {
        var goal: Double??
        var cards: [CardID]?
        var tags: Int?
    }

    private struct StoreProbe: View {
        let drawn: Drawn
        var body: some View { VStack { GoalProbe(drawn: drawn); HomeProbe(drawn: drawn); JournalProbe(drawn: drawn) } }
    }

    private struct GoalProbe: View {
        let drawn: Drawn
        @Environment(\.goals) private var goals
        var body: some View {
            let value = goals.history.value(.steps, on: .now)
            drawn.goal = .some(value)
            return Text(verbatim: "\(value ?? 0)")
        }
    }

    private struct HomeProbe: View {
        let drawn: Drawn
        @Environment(\.homeCards) private var home
        var body: some View {
            drawn.cards = home.cards
            return Text(verbatim: "\(home.cards.count)")
        }
    }

    private struct JournalProbe: View {
        let drawn: Drawn
        @Environment(\.journal) private var journal
        var body: some View {
            drawn.tags = journal.entries.count
            return Text(verbatim: "\(journal.entries.count)")
        }
    }

    // MARK: Outside the container

    /// An iCloud import writes to the store file without going through the container's contexts, as a second container
    /// on the same file does.
    @Test func changesAroundTheContainerShow() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try ModelStores.makeContainer(in: directory)
        let store = GoalStore(container: container, source: SampleDataSource())
        let elsewhere = try ModelStores.makeContainer(in: directory)
        let change = goal(7_000)
        elsewhere.mainContext.insert(change)
        try elsewhere.mainContext.save()
        #expect(await eventually { store.history.value(.steps, on: today) == 7_000 })
        change.value = 7_500
        try elsewhere.mainContext.save()
        #expect(await eventually { store.history.value(.steps, on: today) == 7_500 })
    }

    // MARK: Health data

    /// A health import saves many times and changes nothing these stores read. Rows left unsaved in the main context
    /// give a fetch away, because it would include them.
    @Test func healthSavesCauseNoFetch() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try ModelStores.makeContainer(in: directory)
        container.mainContext.autosaveEnabled = false
        let goals = GoalStore(container: container, source: SampleDataSource())
        let home = HomeStore(container: container)
        let journal = JournalStore(container: container)
        container.mainContext.insert(goal(7_000))
        container.mainContext.insert(HomeCard(steps, position: 0))
        container.mainContext.insert(JournalEntry(day: today, tag: .alcohol, amount: 1))

        let importer = ModelContext(container)
        let summary = DaySummary(day: today, dayKey: DayKey.make(today, calendar: .current), source: "test")
        let workout = WorkoutRecord(WorkoutSummary(id: "test", start: today, duration: 60, storedName: nil, symbol: "figure.run",
                                                   energyKcal: nil, averageHeartRate: nil))
        importer.insert(summary)
        importer.insert(workout)
        try importer.save()
        summary.standHours = 3
        try importer.save()
        importer.delete(workout)
        try importer.save()
        // Notifications arrive on a later turn of the main queue.
        try await Task.sleep(for: .seconds(1))
        #expect(goals.history.isEmpty)
        #expect(home.isEmpty)
        #expect(journal.entries.isEmpty)

        // A save of both kinds of data still counts.
        summary.standHours = 4
        importer.insert(JournalEntry(day: today, tag: .caffeine, amount: 1))
        try importer.save()
        #expect(await eventually { journal.entries.count == 2 && !goals.history.isEmpty && home.cards == [steps] })
    }
}
