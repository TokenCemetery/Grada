import Foundation
import SwiftData

/// Writes the Home layout: the saved cards and their positions.
@MainActor
struct HomeStore {
    let context: ModelContext

    /// Saves the persona's cards as a fresh Home. On failure they're undone, so another try doesn't add a second set.
    func seed(_ persona: CardPersona) throws {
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

    /// Adds `card` after every saved card, `saved` sorted by position.
    func add(_ card: CardID, after saved: [HomeCard]) {
        context.insert(HomeCard(card, position: (saved.last?.position ?? -1) + 1))
    }

    /// Deletes `removed` and numbers `remaining` in their order.
    func delete(_ removed: [HomeCard], remaining: [HomeCard]) {
        for card in removed { context.delete(card) }
        reorder(remaining)
    }

    /// Numbers `ordered` from 0 in their order.
    func reorder(_ ordered: [HomeCard]) {
        for (position, card) in ordered.enumerated() where card.position != position {
            card.position = position
        }
    }

    /// A second device can pick its starting cards before iCloud delivers the existing ones, so the same card can
    /// arrive twice. Keeps the first of each kind and variant, `cards` sorted by position.
    func removeDuplicates(_ cards: [HomeCard]) {
        var seen = Set<CardID>()
        for card in cards {
            guard let id = card.cardID, !seen.insert(id).inserted else { continue }
            context.delete(card)
        }
    }
}
