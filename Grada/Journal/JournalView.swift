import Combine
import SwiftData
import SwiftUI

/// Tags for today or a past day, grouped like the tag list. Amount tags show a stepper once marked.
struct JournalView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @Environment(HomeModel.self) private var homeModel
    @Query private var goalChanges: [GoalChange]
    @State private var morning: DailyReport?
    @State private var evening: DailyReport?
    /// The days `morning` and `evening` are for: another day's stay on screen, dimmed, while the shown day's load.
    @State private var morningDay: Date?
    @State private var eveningDay: Date?
    @State private var reportCache = ReportCache()
    /// A report row's detail screen.
    @State private var openedRoute: MetricRoute?
    @Query private var allEntries: [JournalEntry]
    @State private var day = Calendar.current.startOfDay(for: .now)
    /// Changes on every save, for the haptic and the checkmark bounce.
    @State private var saves = 0
    /// The last 90 nights, for how Alcohol and Caffeine change the night after.
    @State private var nights: [Date: [TagEffect.Metric: Double]]?
    /// Tags health data suggests for the shown day, and the day they're for.
    @State private var suggestions: (day: Date, items: [JournalSuggestion]) = (.distantPast, [])
    /// The shown day's cycle day from periods logged in Apple Health, and the day it's for; read-only (#137).
    @State private var cycleDay: (day: Date, number: Int?) = (.distantPast, nil)
    /// Suggestions the user dismissed, as "dayKey:tag".
    @AppStorage(SettingsKey.dismissedJournalSuggestions) private var dismissed = ""

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: .now) }
    private var store: JournalStore { JournalStore(context: modelContext) }

    /// The shown day's entries; the first wins if iCloud delivered duplicates.
    private var entries: [JournalTag: JournalEntry] {
        let key = DayKey.make(day, calendar: calendar)
        var result: [JournalTag: JournalEntry] = [:]
        for entry in allEntries where entry.dayKey == key {
            if let tag = entry.tag, result[tag] == nil { result[tag] = entry }
        }
        return result
    }

    /// The first tag row, which "Log Tags" scrolls to.
    private static let firstTag = JournalTag.Group.allCases.first!.tags.first!.id

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        DayPicker(day: $day, today: today, isSaved: !entries.isEmpty, saves: saves)
                        if cycleDay.day == day, let number = cycleDay.number {
                            Label("Cycle day \(number)", systemImage: "drop")
                                .foregroundStyle(.secondary)
                        }
                        // The tags sit below both reports, several screens down on a phone; this says Journal takes
                        // input and goes straight there, for the shown day (#283).
                        Button {
                            // A quarter down, so the Tags heading and the group's title stay in view above it.
                            withAnimation { proxy.scrollTo(Self.firstTag, anchor: UnitPoint(x: 0.5, y: 0.25)) }
                        } label: {
                            Label("Log Tags", systemImage: "tag")
                        }
                        .accessibilityHint(Text("Scrolls to the tags for the shown day"))
                    }
                    Section {
                        VStack(spacing: 24) {
                            let advice = ReportAdvice.rows(morning: morning, evening: evening)
                            if !advice.isEmpty {
                                RecommendationsView(rows: advice)
                                    .opacity(morningDay == day && eveningDay == day ? 1 : 0.4)
                            }
                            ReportColumns(morning: morning, evening: evening, morningIsStale: morning != nil && morningDay != day,
                                          eveningIsStale: evening != nil && eveningDay != day, day: day) { openedRoute = $0 }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } footer: {
                        // The tags' title and explanation sit just above them, the title like the reports' headers.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tags", comment: "Journal header above the tags logged for the day, e.g. Alcohol or Illness.")
                                .font(.headline)
                                // Not .secondary: in a footer, already secondary, that's a shade lighter than the reports'.
                                .foregroundStyle(Color(.secondaryLabel))
                                .textCase(nil)
                                .accessibilityAddTraits(.isHeader)
                            Text("Log what happened during the day: Grada links it to the night after, so evening drinks go on the day you had them.\n\nA dashed circle is a tag Grada suggests from your health data: tap it to keep it.\n\nTags are saved as you tap them.")
                        }
                        .padding(.top, 16)
                    }
                    let captions = effectCaptions
                    let suggested = shownSuggestions
                    ForEach(JournalTag.Group.allCases, id: \.self) { group in
                        Section {
                            ForEach(group.tags) { row($0, caption: captions[$0], suggestion: suggested[$0]) }
                        } header: {
                            Text(group.title)
                        } footer: {
                            // Explains the captions on Alcohol and Caffeine, which are Lifestyle tags.
                            if group == .lifestyle {
                                Text("Under Alcohol and Caffeine, the night after days you logged them is compared with nights after days you logged other tags in the last \(TagEffect.windowDays) days. A change shows only when it's clearly bigger than how much your nights vary, each side needs \(TagEffect.minimumNights) nights, and nights after Illness or Night shift are left out.")
                            }
                        }
                    }
                }
                .tabTitle("Journal")
                // A grouped list starts with a tall gap the other tabs don't have.
                .contentMargins(.top, 8, for: .scrollContent)
                .toolbar {
                    NavigationLink { MonthSummaryView(day: day) } label: {
                        Label("Month Summary", systemImage: "calendar.badge.clock")
                    }
                }
                .sensoryFeedback(.selection, trigger: saves)
                .navigationDestination(for: MetricRoute.self) { MetricDetailView(route: $0) }
                .navigationDestination(item: $openedRoute) { MetricDetailView(route: $0) }
                .navigationDestination(for: WorkoutRoute.self) { WorkoutDetailView(workout: $0.workout) }
                // Reloads for another day and whenever new Health data is saved.
                .task(id: ReportKey(day: day, revision: homeModel.importer?.revision ?? 0, goals: GoalHistory(goalChanges))) {
                    await loadReports()
                }
                .task(id: homeModel.importer?.revision ?? 0) {
                    nights = try? await TagEffect.nights(source: healthSource)
                }
                .task(id: ReportKey(day: day, revision: homeModel.importer?.revision ?? 0)) {
                    let number = await Cycle.day(on: day, source: healthSource, calendar: calendar)
                    guard !Task.isCancelled else { return }
                    cycleDay = (day, number)
                }
                .task(id: SuggestionKey(day: day, revision: homeModel.importer?.revision ?? 0, alcoholDayBefore: alcoholDayBefore)) {
                    let items = (try? await JournalSuggestion.load(day: day, alcoholDayBefore: alcoholDayBefore,
                                                                   source: healthSource, calendar: calendar)) ?? []
                    guard !Task.isCancelled else { return }
                    suggestions = (day, items)
                }
                // A tapped report notification opens today's.
                .onChange(of: NotificationRouter.shared.journalRequests) { day = today }
                // Posted at midnight, or on wake if the phone slept through it. Left on the day that was today, the view
                // would log the new day's tags on yesterday (#160).
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                    if day == calendar.dayStart(byAdding: -1, to: today) { day = today }
                }
            }
        }
    }

    private struct ReportKey: Equatable {
        let day: Date
        let revision: Int
        var goals = GoalHistory()
    }

    /// Both reports at once, each shown as soon as it's in; then the day before, so the previous-day button finds
    /// it ready (#257).
    private func loadReports() async {
        let day = day
        let inputs = ReportCache.Inputs(revision: homeModel.importer?.revision ?? 0, goals: GoalHistory(goalChanges), today: today)
        await withTaskGroup(of: DailyReport.self) { group in
            for kind in [DailyReport.Kind.morning, .evening] {
                group.addTask {
                    await reportCache.report(kind, day: day, inputs: inputs, source: healthSource, calendar: calendar)
                }
            }
            for await report in group where !Task.isCancelled {
                switch report.kind {
                case .morning: (morning, morningDay) = (report, day)
                case .evening: (evening, eveningDay) = (report, day)
                }
            }
        }
        guard !Task.isCancelled else { return }
        let previous = calendar.dayStart(byAdding: -1, to: day)
        for kind in [DailyReport.Kind.morning, .evening] {
            _ = await reportCache.report(kind, day: previous, inputs: inputs, source: healthSource, calendar: calendar)
        }
    }

    /// Each compared tag's line on the night after, from every logged day and the loaded nights. A day with only
    /// removed tags still gets a key: it was journaled (#239).
    private var effectCaptions: [JournalTag: String] {
        guard let nights else { return [:] }
        var logged: [String: Set<JournalTag>] = [:]
        for entry in allEntries {
            var tags = logged[entry.dayKey] ?? []
            if let tag = entry.tag { tags.insert(tag) }
            logged[entry.dayKey] = tags
        }
        return TagEffect.effects(logged: logged, nights: nights, calendar: calendar).mapValues(TagEffect.caption)
    }

    private var alcoholDayBefore: Bool {
        let key = DayKey.make(calendar.dayStart(byAdding: -1, to: day), calendar: calendar)
        return allEntries.contains { $0.dayKey == key && $0.tag == .alcohol }
    }

    /// The shown day's suggestions by tag, without tags already logged or dismissed.
    private var shownSuggestions: [JournalTag: JournalSuggestion] {
        guard suggestions.day == day else { return [:] }
        let logged = entries
        let key = DayKey.make(day, calendar: calendar)
        let dismissedKeys = Set(dismissed.split(separator: ",").map(String.init))
        return Dictionary(suggestions.items.filter { logged[$0.tag] == nil && !dismissedKeys.contains("\(key):\($0.tag.rawValue)") }
            .map { ($0.tag, $0) }) { first, _ in first }
    }

    private func dismiss(_ suggestion: JournalSuggestion) {
        // The latest 200 are plenty: suggestions only show for days someone goes back to.
        let keys = dismissed.split(separator: ",").map(String.init) + ["\(DayKey.make(day, calendar: calendar)):\(suggestion.tag.rawValue)"]
        dismissed = keys.suffix(200).joined(separator: ",")
    }

    private struct SuggestionKey: Equatable {
        let day: Date
        let revision: Int
        let alcoholDayBefore: Bool
    }

    @ViewBuilder
    private func row(_ tag: JournalTag, caption: String?, suggestion: JournalSuggestion?) -> some View {
        let entry = entries[tag]
        // Illness comes from vitals alone, so it says it isn't a diagnosis (#107).
        let caption = suggestion.map {
            $0.tag == .illness ? String(localized: "Suggested · \($0.reason) · not a diagnosis")
                : String(localized: "Suggested · \($0.reason)")
        } ?? caption
        HStack {
            Button {
                store.toggle(tag, on: day)
                if let amount = suggestion?.amount { store.setAmount(amount, for: tag, on: day) }
                saves += 1
            } label: {
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tag.title)
                            if let caption {
                                Text(caption).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: tag.symbol)
                    }
                    Spacer()
                    Image(systemName: entry != nil ? "checkmark.circle.fill" : suggestion != nil ? "circle.dashed" : "circle")
                        .foregroundStyle(entry != nil || suggestion != nil ? Color.accentColor : Color.secondary)
                        .imageScale(.large)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tag.title)
            .accessibilityValue(caption ?? "")
            .accessibilityAddTraits(entry == nil ? [] : .isSelected)
            if let suggestion {
                Button { dismiss(suggestion) } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .tint(.secondary)
                .accessibilityLabel("Dismiss suggested \(tag.title)")
            }
        }
        if let entry, let amount = tag.amount {
            Stepper(amount.formatted(entry.amount ?? amount.initial),
                    value: Binding(get: { entry.amount ?? amount.initial },
                                   set: {
                                       store.setAmount($0, for: tag, on: day)
                                       saves += 1
                                   }),
                    in: amount.range, step: amount.step)
                .padding(.leading, 36)
        }
    }
}

/// Previous and next day around the date, which opens a calendar to jump to any past day.
private struct DayPicker: View {
    @Binding var day: Date
    let today: Date
    /// Every tap saves at once, and there's no Save button: a checkmark beside the date says so.
    let isSaved: Bool
    /// Changes on every save, to bounce the checkmark.
    let saves: Int
    @State private var isPickingDay = false
    private let calendar = Calendar.current

    var body: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous day")
            Spacer()
            Button { isPickingDay = true } label: {
                Text(title).font(.headline).foregroundStyle(.primary)
            }
            .overlay(alignment: .trailing) {
                if isSaved {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .symbolEffect(.bounce, value: saves)
                        .offset(x: 26)
                        .accessibilityLabel("Saved")
                }
            }
            .popover(isPresented: $isPickingDay) {
                DatePicker("Day", selection: Binding(get: { day }, set: {
                    day = calendar.startOfDay(for: $0)
                    isPickingDay = false
                }), in: ...today, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding()
                    .frame(minWidth: 320)
                    .presentationCompactAdaptation(.popover)
            }
            Spacer()
            Button { move(1) } label: { Image(systemName: "chevron.right") }
                .disabled(day >= today)
                .accessibilityLabel("Next day")
        }
        .buttonStyle(.borderless)
    }

    /// "Today", otherwise the weekday and date, with the year only outside the current one.
    private var title: String {
        if day == today { return String(localized: "Today") }
        let format = Date.FormatStyle.dateTime.weekday(.wide).day().month(.abbreviated)
        return calendar.isDate(day, equalTo: today, toGranularity: .year)
            ? day.formatted(format)
            : day.formatted(format.year())
    }

    private func move(_ days: Int) {
        day = min(calendar.dayStart(byAdding: days, to: day), today)
    }
}

/// The day's tags as a wrapped row, for the calendar's day sheet.
struct DayTagsView: View {
    let entries: [JournalEntry]

    var body: some View {
        let tagged = entries.compactMap { entry in entry.tag.map { (tag: $0, amount: entry.amount) } }
            .sorted { JournalTag.allCases.firstIndex(of: $0.tag)! < JournalTag.allCases.firstIndex(of: $1.tag)! }
        if !tagged.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(tagged, id: \.tag) { item in
                    Label(item.tag.label(amount: item.amount), systemImage: item.tag.symbol)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
            }
        }
    }
}

/// Lays children out left to right, wrapping to a new line when the row is full.
private struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([index], size.width, size.height)
            } else {
                current = (current.indices + [index], needed, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

#Preview {
    JournalView()
        .environment(HomeModel(source: SampleDataSource()))
        .environment(\.healthSource, SampleDataSource())
        .modelContainer(for: [JournalEntry.self, GoalChange.self], inMemory: true)
}
