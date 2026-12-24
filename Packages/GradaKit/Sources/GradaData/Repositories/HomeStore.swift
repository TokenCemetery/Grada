import Combine
import Foundation
import GradaDomain
import Observation
import os
import SwiftData

/// A card the user placed on the home screen.
/// Defaults on every property and no unique constraints keep this ready for CloudKit sync.
@Model
final class HomeCard {
    var kindRawValue: String = ""
    var position: Int = 0
    /// Empty for cards saved before variants existed; they show their kind's default variant.
    var variantRawValue: String = ""

    init(_ card: CardID, position: Int) {
        self.kindRawValue = card.kind.rawValue
        self.variantRawValue = card.variant.rawValue
        self.position = position
    }

    /// Stored values as they are, for moving cards between stores.
    init(kindRawValue: String, position: Int, variantRawValue: String) {
        self.kindRawValue = kindRawValue
        self.position = position
        self.variantRawValue = variantRawValue
    }

    /// Nil if the stored kind no longer exists in this app version.
    var kind: CardKind? { CardKind(rawValue: kindRawValue) }

    /// Nil if the stored kind no longer exists or is retired. A variant the kind doesn't offer falls back to its default.
    var cardID: CardID? {
        guard let kind, !kind.isRetired else { return nil }
        let variant = CardVariant(rawValue: variantRawValue).flatMap { kind.variants.contains($0) ? $0 : nil }
        return CardID(kind: kind, variant: variant ?? kind.defaultVariant)
    }
}

/// Reads and writes the Home layout: the saved cards and their positions. One instance, created in `GradaApp`, serves
/// every screen. Only `seed` saves at once; the other changes are left to the main context's autosave.
@Observable
public final class HomeStore: HomeCardsStore {
    /// The saved cards this version knows, in Home's order. Retired kinds, and kinds from a newer version, are left
    /// out but stay stored (#167). iCloud can deliver a card twice, see `removeDuplicates`.
    public private(set) var cards: [CardID] = []
    /// Whether nothing is stored, not even a card this version doesn't know.
    public private(set) var isEmpty = true

    private let container: ModelContainer
    @ObservationIgnored private var changes: AnyCancellable?

    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
        refresh()
        changes = ModelStores.changes(in: container).sink { [weak self] in self?.refresh() }
    }

    /// Reads the store itself, so cards that arrived a moment ago count.
    public func hasSavedCards() throws -> Bool {
        try context.fetchCount(FetchDescriptor<HomeCard>()) > 0
    }

    /// Saves the persona's cards as a fresh Home. On failure they're undone, so another try doesn't add a second set.
    public func seed(_ persona: CardPersona) throws {
        defer { refresh() }
        for (position, card) in persona.cards.enumerated() {
            context.insert(HomeCard(card, position: position))
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Adds `card` after every saved card.
    public func add(_ card: CardID) {
        guard let rows = savedRows() else { return }
        context.insert(HomeCard(card, position: (rows.last?.position ?? -1) + 1))
        refresh()
    }

    /// Deletes `removed` and numbers the cards that remain in their order.
    public func delete(_ removed: [CardID]) {
        guard let rows = savedRows() else { return }
        for row in rows {
            if let card = row.cardID, removed.contains(card) { context.delete(row) }
        }
        reorder(cards.filter { !removed.contains($0) })
    }

    /// Numbers `ordered` from 0 in their order.
    public func reorder(_ ordered: [CardID]) {
        guard var rows = savedRows() else { return }
        for (position, card) in ordered.enumerated() {
            // Taken out once numbered, so a card stored twice gets both its rows numbered.
            guard let index = rows.firstIndex(where: { $0.cardID == card }) else { continue }
            let row = rows.remove(at: index)
            if row.position != position { row.position = position }
        }
        refresh()
    }

    /// A second device can pick its starting cards before iCloud delivers the existing ones, so the same card can
    /// arrive twice. Keeps the first of each kind and variant.
    public func removeDuplicates() {
        guard let rows = savedRows() else { return }
        var seen = Set<CardID>()
        for row in rows {
            guard let id = row.cardID, !seen.insert(id).inserted else { continue }
            context.delete(row)
        }
        refresh()
    }

    private func refresh() {
        guard let rows = savedRows() else { return }
        let latest = rows.compactMap(\.cardID)
        if latest != cards { cards = latest }
        if rows.isEmpty != isEmpty { isEmpty = rows.isEmpty }
    }

    /// Every stored card by position, or nil if they can't be read.
    private func savedRows() -> [HomeCard]? {
        do {
            return try context.fetch(FetchDescriptor<HomeCard>(sortBy: [SortDescriptor(\.position)]))
        } catch {
            Logger(subsystem: "Grada", category: "Home").error("Reading Home cards failed: \(error.localizedDescription)")
            return nil
        }
    }
}
