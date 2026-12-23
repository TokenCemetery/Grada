import GradaDomain
import SwiftData
import SwiftUI

/// Reorder and remove home cards, and add new ones from the gallery.
struct CustomizeView: View {
    /// Home's toolbar symbol for opening this sheet.
    static let symbol = "slider.horizontal.3"

    @Environment(HomeModel.self) private var model
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \HomeCard.position) private var saved: [HomeCard]
    @Query private var goalChanges: [GoalChange]
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial

    /// Saved cards this version knows. Retired kinds, and kinds from a newer version, have no row, so they're left
    /// out of the list and the offsets moving and deleting use (#167).
    private var cards: [HomeCard] { saved.filter { $0.cardID != nil } }

    var body: some View {
        let onHome = Set(cards.compactMap(\.cardID))
        NavigationStack {
            List {
                Section("Top cards") {
                    ForEach(topCards.order) { card in
                        Button { topCards.toggle(card) } label: { TopCardRow(card: card, isShown: topCards.shown.contains(card)) }
                            .buttonStyle(.plain)
                    }
                    .onMove { topCards.move(from: $0, to: $1) }
                }
                Section("On Home") {
                    ForEach(cards) { card in
                        if let id = card.cardID { CardRow(card: id) }
                    }
                    .onMove(perform: move)
                    .onDelete(perform: delete)
                }
                ForEach(CardCategory.allCases, id: \.self) { category in
                    let available = CardID.gallery.filter { $0.kind.category == category && !onHome.contains($0) }
                    if !available.isEmpty {
                        Section(category.addTitle) {
                            ForEach(available) { card in
                                Button { add(card) } label: {
                                    HStack {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(.green)
                                            .font(.title3)
                                        CardRow(card: card)
                                        if model.snapshots[card].map({ $0.value == nil }) == true {
                                            Text("No data yet").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .tint(.primary)
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
            .task {
                // Find out which gallery cards have data, for the "No data yet" labels. From data already imported:
                // Home imports on its own refreshes.
                let missing = CardID.gallery.filter { model.snapshots[$0] == nil }
                if !missing.isEmpty { await model.reload(missing, goals: GoalHistory(goalChanges)) }
            }
        }
    }

    private func add(_ card: CardID) {
        withAnimation {
            HomeStore(context: modelContext).add(card, after: saved)
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = cards
        ordered.move(fromOffsets: source, toOffset: destination)
        HomeStore(context: modelContext).reorder(ordered)
    }

    private func delete(at offsets: IndexSet) {
        var remaining = cards
        remaining.remove(atOffsets: offsets)
        HomeStore(context: modelContext).delete(offsets.map { cards[$0] }, remaining: remaining)
    }
}

private struct TopCardRow: View {
    let card: TopCard
    let isShown: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: card.symbol)
                .foregroundStyle(CardCategory.status.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title)
                Text(card.summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // An outline when hidden, so the row reads as one of several to pick, not a single choice.
            Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

private struct CardRow: View {
    let card: CardID

    var body: some View {
        let kind = card.kind
        let size = switch kind.size {
        case .square: String(localized: "Square", comment: "Card size: one column")
        case .wide: String(localized: "Wide", comment: "Card size: two columns")
        case .big: String(localized: "Big", comment: "Card size: two columns, two squares tall")
        }
        HStack(spacing: 12) {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.category.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(kind.title)
                Text(kind.variants.count > 1 ? String(localized: "\(card.variant.title) · \(size)") : size)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

#Preview {
    CustomizeView()
        .environment(HomeModel(source: SampleDataSource()))
        .modelContainer(for: [HomeCard.self, GoalChange.self], inMemory: true)
}
