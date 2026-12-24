#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// Reorder and remove home cards, and add new ones from the gallery.
struct CustomizeView: View {
    /// Home's toolbar symbol for opening this sheet.
    static let symbol = "slider.horizontal.3"

    @Environment(HomeModel.self) private var model
    @Environment(\.homeCards) private var home
    @Environment(\.dismiss) private var dismiss
    @Environment(\.goals) private var goals
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial

    var body: some View {
        let onHome = Set(home.cards)
        NavigationStack {
            List {
                Section(String(localized: "Top cards", bundle: .module)) {
                    ForEach(topCards.order) { card in
                        Button { topCards.toggle(card) } label: { TopCardRow(card: card, isShown: topCards.shown.contains(card)) }
                            .buttonStyle(.plain)
                    }
                    .onMove { topCards.move(from: $0, to: $1) }
                }
                Section(String(localized: "On Home", bundle: .module)) {
                    ForEach(home.cards) { CardRow(card: $0) }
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
                                        if model.states[card]?.value.map({ $0.value == nil }) == true {
                                            Text("No data yet", bundle: .module).font(.caption).foregroundStyle(.secondary)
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
            .navigationTitle(Text("Customize", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(String(localized: "Done", bundle: .module)) { dismiss() }.fontWeight(.semibold)
            }
            .task {
                // Find out which gallery cards have data, for the "No data yet" labels. From data already imported:
                // Home imports on its own refreshes.
                let missing = CardID.gallery.filter { model.states[$0]?.value == nil }
                if !missing.isEmpty { await model.reload(missing, goals: goals.history) }
            }
        }
    }

    private func add(_ card: CardID) {
        withAnimation {
            home.add(card)
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = home.cards
        ordered.move(fromOffsets: source, toOffset: destination)
        home.reorder(ordered)
    }

    private func delete(at offsets: IndexSet) {
        home.delete(offsets.map { home.cards[$0] })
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
        case .square: String(localized: "Square", bundle: .module, comment: "Card size: one column")
        case .wide: String(localized: "Wide", bundle: .module, comment: "Card size: two columns")
        case .big: String(localized: "Big", bundle: .module, comment: "Card size: two columns, two squares tall")
        }
        HStack(spacing: 12) {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.category.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(kind.title)
                Text(kind.variants.count > 1 ? String(localized: "\(card.variant.title) · \(size)", bundle: .module) : size)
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
}
#endif
