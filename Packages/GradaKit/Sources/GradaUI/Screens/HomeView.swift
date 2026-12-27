#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

public struct HomeView: View {
    @Environment(HomeModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homeCards) private var home
    @Environment(\.goals) private var goals
    @Environment(\.healthImports) private var imports
    @AppStorage(EnteredProfile.birthDateKey) private var enteredBirthDate: Double = 0
    @AppStorage(EnteredProfile.sexKey) private var enteredSex = ""
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial
    @State private var isCustomizing = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if imports.canImport {
                        if let progress = imports.historyProgress {
                            ImportProgressView(progress: progress, source: imports.historySource ?? "Apple Health")
                        } else if let source = imports.importing.first {
                            ImportActivityView(title: Text("Importing from \(source.text)…", bundle: .module))
                        } else if model.isRefreshing {
                            // The rest of a refresh: goals, the morning report, widgets and cards (#260).
                            ImportActivityView(title: Text("Updating your cards…", bundle: .module))
                        }
                    }
                    if model.showsEmptyGuide { EmptyHomeGuide() }
                    ForEach(topCards.shown) { topCard in
                        switch topCard {
                        case .healthStatus: card(CardID(kind: .healthStatus))
                        case .overallStatus: OverallStatusCard(states: model.states)
                        case .dayProgress: DayProgressCard(states: model.states)
                        }
                    }
                    HomeGrid(items: home.cards) { card($0) }
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom)
                .readableWidth()
            }
            .background(Color(.systemGroupedBackground))
            .tabTitle(Text("Today", bundle: .module))
            .navigationDestination(for: MetricRoute.self) { MetricDetailView(route: $0) }
            .navigationDestination(for: WorkoutRoute.self) { WorkoutDetailView(workout: $0.workout) }
            .toolbar {
                // Named like the sheet it opens and the onboarding footer that points to it (#290).
                Button(String(localized: "Customize", bundle: .module), systemImage: CustomizeView.symbol) { isCustomizing = true }
                    .accessibilityHint(Text("Choose and order the cards on Home", bundle: .module))
            }
            .refreshable { await model.pulledToRefresh() }
            .sheet(isPresented: $isCustomizing) {
                CustomizeView()
            }
        }
        // The model reloads what each change affects.
        .task { await model.appeared(topCards: topCards) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.returnedToApp() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            model.timeChanged()
        }
        .onChange(of: home.cards) { model.cardsChanged(from: $0, to: $1) }
        .onChange(of: topCards) { model.topCardsChanged(topCards) }
        .onChange(of: imports.revision) { model.importsChanged() }
        .onChange(of: goals.history) { model.goalsChanged() }
        .onChange(of: "\(enteredBirthDate) \(enteredSex)") { model.enteredProfileChanged() }
    }

    private func card(_ card: CardID) -> some View {
        CardLink(kind: card.kind, snapshot: model.states[card]?.value, loadFailed: model.states[card]?.isFailed == true)
    }
}

extension View {
    /// Centers content in a column of limited width, so wide screens (iPad, landscape) don't stretch it.
    func readableWidth() -> some View {
        frame(maxWidth: 720).frame(maxWidth: .infinity)
    }

    /// A tab's title: large like the Calendar's, but on the same row as the toolbar buttons instead of a row of its own.
    func tabTitle(_ title: Text) -> some View {
        // Still set: it names the back button on screens opened from the tab.
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { TabTitle(title: title) }
    }
}

private struct TabTitle: ToolbarContent {
    let title: Text

    var body: some ToolbarContent {
        // Replaces the small centered title, which would repeat the large one.
        ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
        if #available(iOS 26, *) {
            // Without this, iOS 26 draws a glass bubble around the title as if it were a button.
            label.sharedBackgroundVisibility(.hidden)
        } else {
            label
        }
    }

    private var label: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            title
                .font(.largeTitle.bold())
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// Cards packed by `HomeLayout` into rows of equal columns: 3 where there's room, as on iPad
/// or a landscape iPhone, otherwise 2. At accessibility text sizes every card takes the full width,
/// so titles and comparison lines stay whole (#266).
struct HomeGrid<Item: HomeLayoutItem & Identifiable, Card: View>: View {
    let items: [Item]
    @ViewBuilder let card: (Item) -> Card
    @State private var fittingColumns = 2
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: Int { dynamicTypeSize.isAccessibilitySize ? 1 : fittingColumns }

    var body: some View {
        VStack(spacing: ColumnsLayout.spacing) {
            ForEach(HomeLayout.rows(for: items, columns: columns), id: \.self) { row in
                switch row {
                case .cards(let cards):
                    let squares = cards.count { $0.size == .square }
                    ColumnsLayout(columns: columns) {
                        ForEach(cards) { item in
                            card(item).layoutValue(key: ColumnSpan.self, value: item.size == .square ? 1 : columns - squares)
                        }
                    }
                case .big(let item, let beside):
                    let besideColumns = columns - 2
                    ColumnsLayout(columns: columns) {
                        card(item).layoutValue(key: ColumnSpan.self, value: 2)
                        VStack(spacing: ColumnsLayout.spacing) {
                            ForEach([beside.prefix(besideColumns), beside.dropFirst(besideColumns)], id: \.self) { squares in
                                ColumnsLayout(columns: besideColumns) {
                                    ForEach(squares) { card($0) }
                                }
                            }
                        }
                        .layoutValue(key: ColumnSpan.self, value: besideColumns)
                    }
                }
            }
        }
        // 540pt keeps 3 columns at least about as wide as a square card is tall.
        .onGeometryChange(for: Int.self) { $0.size.width >= 540 ? 3 : 2 } action: { fittingColumns = $0 }
    }
}

// Layout reads the key outside the main actor, so it must not inherit the target's MainActor default.
nonisolated private struct ColumnSpan: LayoutValueKey {
    static let defaultValue = 1
}

/// Places cards side by side on a grid of equal columns. Each card spans `ColumnSpan` columns,
/// and every card is stretched to the row's tallest card.
private struct ColumnsLayout: Layout {
    static let spacing: CGFloat = 12
    let columns: Int

    private func widths(_ subviews: Subviews, in width: CGFloat) -> [CGFloat] {
        let column = (width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return subviews.map {
            let span = CGFloat($0[ColumnSpan.self])
            return column * span + Self.spacing * (span - 1)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let height = zip(subviews, widths(subviews, in: width))
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            .max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Self.spacing
        }
    }
}

/// Shown on a Home without any readings: where to check what Grada can read, and where to import from (#280).
private struct EmptyHomeGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No readings yet", bundle: .module)
                .font(.subheadline.weight(.semibold))
            Text("Grada hasn't found any health data. If your watch or apps record it, check what Grada can read from Apple Health, or import it from another source.", bundle: .module)
                .font(.caption)
                .foregroundStyle(.secondary)
            // Side by side where they fit; stacked at large text sizes or in longer languages.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private var actions: some View {
        NavigationLink { AppleHealthView() } label: {
            Label(String(localized: "Check Health Access", bundle: .module), systemImage: "heart.text.square")
        }
        NavigationLink { DataSourcesView() } label: {
            Label(String(localized: "Import Data", bundle: .module), systemImage: "square.and.arrow.down")
        }
    }
}

private struct ImportProgressView: View {
    let progress: Double
    /// The source importing now; the bar covers every source that has history to import.
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Importing your \(source) history", bundle: .module)
                .font(.subheadline.weight(.semibold))
            ProgressView(value: progress)
            Text("Recent days are ready. Older data keeps loading while you use the app.", bundle: .module)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Any import besides the history's, or the rest of a refresh, neither of which has measurable progress.
private struct ImportActivityView: View {
    let title: Text

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            title
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

#Preview {
    HomeView()
        .environment(HomeModel(source: SampleDataSource()))
}
#endif
