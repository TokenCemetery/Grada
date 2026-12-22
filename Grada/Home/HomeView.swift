import os
import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(HomeModel.self) private var model
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \HomeCard.position) private var cards: [HomeCard]
    @Query private var goalChanges: [GoalChange]
    @Environment(\.healthSource) private var healthSource
    @AppStorage(EnteredProfile.birthDateKey) private var enteredBirthDate: Double = 0
    @AppStorage(EnteredProfile.sexKey) private var enteredSex = ""
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial
    @State private var isCustomizing = false
    /// Refreshes running now: launch and a return to the app can overlap a pull to refresh.
    @State private var refreshes = 0
    @State private var checkedGoalDay: Date?

    private var cardIDs: [CardID] { cards.compactMap(\.cardID) }
    /// Every card Home shows or draws from: the top cards', then the grid's.
    private var shownCards: [CardID] { topCards.shown.flatMap(\.cards) + cardIDs }
    private var goals: GoalHistory { GoalHistory(goalChanges) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let importer = model.importer {
                        if let progress = importer.historyProgress {
                            ImportProgressView(progress: progress, source: importer.historySource ?? "Apple Health")
                        } else if let source = importer.importing.first {
                            ImportActivityView(title: "Importing from \(source)…")
                        } else if refreshes > 0 {
                            // The rest of a refresh: goals, the morning report, widgets and cards (#260).
                            ImportActivityView(title: "Updating your cards…")
                        }
                    }
                    if showsEmptyGuide { EmptyHomeGuide() }
                    ForEach(topCards.shown) { topCard in
                        switch topCard {
                        case .healthStatus: card(CardID(kind: .healthStatus))
                        case .overallStatus: OverallStatusCard(snapshots: model.snapshots)
                        case .dayProgress: DayProgressCard(snapshots: model.snapshots)
                        }
                    }
                    HomeGrid(items: cardIDs) { card($0) }
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom)
                .readableWidth()
            }
            .background(Color(.systemGroupedBackground))
            .tabTitle("Today")
            .navigationDestination(for: MetricRoute.self) { MetricDetailView(route: $0) }
            .navigationDestination(for: WorkoutRoute.self) { WorkoutDetailView(workout: $0.workout) }
            .toolbar {
                // Named like the sheet it opens and the onboarding footer that points to it (#290).
                Button("Customize", systemImage: CustomizeView.symbol) { isCustomizing = true }
                    .accessibilityHint(Text("Choose and order the cards on Home"))
            }
            .refreshable { await refresh(.userRefresh) }
            .sheet(isPresented: $isCustomizing) {
                CustomizeView()
            }
        }
        .task {
            // Once per launch: the task runs again each time the Home tab appears, with nothing new to show (#268).
            guard !model.didFirstLoad else { return }
            // Data already imported first: the import can take minutes on launch while the history imports or the
            // permission sheet waits, and Health Status has no other way in (#178).
            await model.reload(shownCards, goals: goals)
            // Leaving the tab cancels the task; the next visit then loads again.
            if !Task.isCancelled { model.didFirstLoad = true }
            await refresh(.newData)
        }
        // A backstop for changes the sources didn't report; cards reload only if it finds any (#268).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh(.appReturned) } }
        }
        // Midnight, also when it passed while the app was suspended: "Today" and "last n days" mean other days now.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task {
                await reviewGoals()
                await model.reload(shownCards, goals: goals)
            }
        }
        .onChange(of: cardIDs) { oldCards, newCards in
            removeDuplicateCards()
            let added = newCards.filter { !oldCards.contains($0) && model.snapshots[$0] == nil }
            if !added.isEmpty { Task { await model.reload(added, goals: goals) } }
        }
        .onChange(of: topCards) {
            let added = topCards.shown.flatMap(\.cards).filter { model.snapshots[$0] == nil }
            if !added.isEmpty { Task { await model.reload(added, goals: goals) } }
        }
        .onChange(of: model.importer?.revision) {
            Task { await model.reload(shownCards, goals: goals) }
        }
        .onChange(of: goals) {
            Task { await model.reload(shownCards, goals: goals) }
        }
        // Age and sex entered in Settings › Profile change many cards' zones and ratings.
        .onChange(of: "\(enteredBirthDate) \(enteredSex)") {
            Task { await model.reload(shownCards, goals: goals) }
        }
    }

    /// Nothing imported yet and nothing importing: an empty read can't tell denied access from missing records, so
    /// Home points to both instead of waiting for data that may never come (#280). `hasNoData` is only set once a
    /// reload has finished, and cards whose reads fail with access denied never load, so it doesn't wait for them.
    private var showsEmptyGuide: Bool {
        model.hasNoData && refreshes == 0 && model.importer?.historyProgress == nil
            && model.importer?.importing.isEmpty ?? true
    }

    private func card(_ card: CardID) -> some View {
        CardLink(kind: card.kind, snapshot: model.snapshots[card])
    }

    private func refresh(_ reason: RecentImportReason) async {
        refreshes += 1
        defer { refreshes -= 1 }
        // Let late measurements arrive before closing the previous week's review.
        await model.importer?.importRecent(reason)
        await reviewGoals()
        // Other refreshes reload through revision and goal changes. Pull-to-refresh always reads afresh (#268).
        if reason == .userRefresh {
            model.importer?.readCache.clear()
            await model.reload(shownCards, goals: GoalHistory.orEmpty(context: modelContext))
        }
    }

    private func reviewGoals() async {
        let store = GoalStore(context: modelContext, source: healthSource)
        let day = Calendar.current.startOfDay(for: .now)
        // At midnight an existing observation can become a completed day or week without a new import.
        if checkedGoalDay != day {
            do {
                if try await store.recalibrateIfNeeded() { await model.importer?.publishUpdates?() }
                checkedGoalDay = day
            } catch {
                Logger(subsystem: "Grada", category: "Goals").error("Calibrating goals failed: \(error.localizedDescription)")
            }
        }
        do {
            try await store.adjustIfNeeded {
                try await SnapshotBuilder(source: healthSource).shouldHoldGoalIncreases()
            }
        } catch {
            Logger(subsystem: "Grada", category: "Goals").error("Adjusting goals failed: \(error.localizedDescription)")
        }
    }

    private func removeDuplicateCards() {
        HomeStore(context: modelContext).removeDuplicates(cards)
    }
}

extension View {
    /// Centers content in a column of limited width, so wide screens (iPad, landscape) don't stretch it.
    func readableWidth() -> some View {
        frame(maxWidth: 720).frame(maxWidth: .infinity)
    }

    /// A tab's title: large like the Calendar's, but on the same row as the toolbar buttons instead of a row of its own.
    func tabTitle(_ title: LocalizedStringKey) -> some View {
        // Still set: it names the back button on screens opened from the tab.
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { TabTitle(title: title) }
    }
}

private struct TabTitle: ToolbarContent {
    let title: LocalizedStringKey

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
            Text(title)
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
            Text("No readings yet")
                .font(.subheadline.weight(.semibold))
            Text("Grada hasn't found any health data. If your watch or apps record it, check what Grada can read from Apple Health, or import it from another source.")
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
        NavigationLink { DataSourceView() } label: {
            Label("Check Health Access", systemImage: "heart.text.square")
        }
        NavigationLink { ImportView() } label: {
            Label("Import Data", systemImage: "square.and.arrow.down")
        }
    }
}

private struct ImportProgressView: View {
    let progress: Double
    /// The source importing now; the bar covers every source that has history to import.
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Importing your \(source) history")
                .font(.subheadline.weight(.semibold))
            ProgressView(value: progress)
            Text("Recent days are ready. Older data keeps loading while you use the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Any import besides the history's, or the rest of a refresh, neither of which has measurable progress.
private struct ImportActivityView: View {
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(title)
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
        .modelContainer(for: [HomeCard.self, GoalChange.self], inMemory: true)
}
