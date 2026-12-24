import SwiftUI
import Testing
import UIKit
@testable import GradaDomain
@testable import GradaPresentation
@testable import GradaUI

/// A long comparison wraps in full and makes its card taller instead of ending in "…" (#287).
@MainActor
struct CardLayoutTests {
    /// Two-column square widths on small and large phones. Past the square's spare room, each extra line of the
    /// comparison makes the card that much taller; under the old two-line cap it didn't grow at all.
    @Test(arguments: [141.5, 150.5], [DynamicTypeSize.large, .xxxLarge])
    func comparisonKeepsEveryFactor(width: CGFloat, size: DynamicTypeSize) {
        for reason in ["Resting HR above baseline · 2 more factors",
                       "Пульс в покое выше базового · ещё 2 фактора",
                       "FC au repos au-dessus de la référence · 2 autres facteurs",
                       "Ruhepuls über dem Basiswert · 2 weitere Faktoren"] {
            let long = Array(repeating: reason, count: 2).joined(separator: " · ")
            let longer = Array(repeating: reason, count: 3).joined(separator: " · ")
            let grown = cardHeight(longer, width: width, size: size) - cardHeight(long, width: width, size: size)
            let needed = textHeight(longer, width: width, size: size) - textHeight(long, width: width, size: size)
            #expect(needed > 0)
            #expect(abs(grown - needed) < 1, "\(reason) at \(width) pt, \(size): card grew \(grown) pt of \(needed)")
        }
    }

    private func snapshot(_ comparison: String) -> CardSnapshot {
        var snapshot = CardSnapshot(period: "Today", value: "62")
        snapshot.comparison = comparison
        return snapshot
    }

    private func cardHeight(_ comparison: String, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        height(CardView(kind: .recovery, snapshot: snapshot(comparison)), width: width, size: size)
    }

    /// The comparison alone, in the card's font, less the card's padding.
    private func textHeight(_ comparison: String, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        height(Text(comparison).font(.caption), width: width - 2 * CardView.padding, size: size)
    }

    private func height(_ view: some View, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.dynamicTypeSize(size).frame(width: width))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }
}
