import Foundation
import GradaDomain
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
