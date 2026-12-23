#if os(iOS)
import GradaDesign
import GradaDomain
import GradaPresentation
import SwiftUI

/// One home card: title, period, big value, one comparison line, and a 7-day chart or a detail block.
struct CardView: View {
    let kind: CardKind
    let snapshot: CardSnapshot?
    /// The day the card shows, for the screens its vital tiles open; nil for today.
    var day: Date?
    /// Says the card couldn't load, where a nil snapshot otherwise shows as loading.
    var loadFailed = false
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let squareHeight: CGFloat = 176
    static let padding: CGFloat = 12

    private var color: Color { kind.category.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if kind.valueBesideTitle, let snapshot, snapshot.value != nil {
                // A big value shares the title row, between the text and the icon, so it adds no height.
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(.subheadline.weight(.semibold))
                        Text(snapshot.period).font(.caption).foregroundStyle(.secondary)
                        if let comparison = snapshot.comparison {
                            comparisonText(comparison, snapshot)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    valueText(snapshot, numberFont: .system(.largeTitle, weight: .bold))
                        .fixedSize()
                    Image(systemName: kind.symbol).foregroundStyle(color)
                }
                CardDetailView(detail: snapshot.detail, color: color, day: day)
                    .padding(.top, 8)
            } else if case .workout(let workout)? = snapshot?.detail, let snapshot {
                // The sport leads the title row, like Suunto's Latest activity; the stats run underneath.
                HStack(alignment: .top, spacing: 10) {
                    SportIcon(symbol: workout.symbol)
                    // The sport name takes the title's place; the icon and stats already say it's a workout.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(snapshot.period).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("\(kind.title): \(workout.name), \(snapshot.period)", bundle: .module))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: kind.symbol).foregroundStyle(color)
                }
                CardDetailView(detail: snapshot.detail, color: color, day: day)
                    .padding(.top, 10)
            } else {
                header
                periodAndContent(snapshot)
            }
        }
        .padding(Self.padding)
        // maxHeight lets a card stretch to the tallest card in its grid row.
        .frame(maxWidth: .infinity, minHeight: kind.size == .square ? Self.squareHeight : nil, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var header: some View {
        HStack {
            // 70% lets the longest translated titles fit a square card on a 393pt-wide iPhone (#267).
            // At accessibility sizes a title wraps rather than ending in "…" (#266).
            Text(kind.title).font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Image(systemName: kind.symbol).foregroundStyle(color)
        }
    }

    @ViewBuilder
    private func periodAndContent(_ snapshot: CardSnapshot?) -> some View {
        if let snapshot {
            Text(snapshot.period).font(.caption).foregroundStyle(.secondary)
            if snapshot.value != nil {
                content(snapshot)
            } else {
                noData
            }
        } else if loadFailed {
            Spacer(minLength: 8)
            Text.loadFailed.font(.subheadline).foregroundStyle(.secondary)
        } else {
            Spacer(minLength: 0)
            ProgressView().frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func content(_ snapshot: CardSnapshot) -> some View {
        switch kind.size {
        case .square:
            valueBlock(snapshot)
            Spacer(minLength: 8)
            MiniChart(chart: snapshot.chart, color: chartColor(snapshot))
            CardDetailView(detail: snapshot.detail, color: color, day: day)
        case .wide, .big:
            if snapshot.detail.replacesValue {
                EmptyView()
            } else if snapshot.chart.isBars {
                HStack(alignment: .bottom, spacing: 16) {
                    valueBlock(snapshot)
                    MiniChart(chart: snapshot.chart, color: color).frame(width: 150)
                }
            } else {
                valueBlock(snapshot)
            }
            CardDetailView(detail: snapshot.detail, color: color, day: day)
                .padding(.top, 8)
        }
    }

    private func valueBlock(_ snapshot: CardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            valueText(snapshot)
            if let comparison = snapshot.comparison {
                comparisonText(comparison, snapshot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func valueText(_ snapshot: CardSnapshot, numberFont: Font = ValueText.numberFont) -> some View {
        if kind == .healthStatus || !(snapshot.value ?? "").contains(where: \.isNumber) {
            Text(snapshot.value ?? "")
                .font(.title2.weight(.bold))
                .foregroundStyle(valueColor(snapshot))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            ValueText(value: snapshot.value ?? "", unit: snapshot.unit, numberFont: numberFont)
                .foregroundStyle(valueColor(snapshot))
        }
    }

    /// It explains the number, so it never ends in "…" (#266): it wraps to as many lines as it needs at every text
    /// size, and a long one makes its card and row taller rather than hiding factors (#287).
    private func comparisonText(_ comparison: String, _ snapshot: CardSnapshot) -> some View {
        Text(comparison)
            .font(.caption)
            .foregroundStyle(comparisonColor(snapshot))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func comparisonColor(_ snapshot: CardSnapshot) -> Color {
        if let rating = snapshot.comparisonRating { return rating.text(colorBlind: colorBlind) }
        return snapshot.comparisonWarns(for: kind) ? Color.warningText : .secondary
    }

    private func valueColor(_ snapshot: CardSnapshot) -> Color {
        snapshot.valueStyle(for: kind).color(colorBlind: colorBlind)
    }

    /// A rated day line takes the rating's color, so the line reads like the value above it.
    private func chartColor(_ snapshot: CardSnapshot) -> Color {
        if case .intraday = snapshot.chart, let rating = snapshot.rating { return rating.text(colorBlind: colorBlind) }
        return color
    }

    private var noData: some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 8)
            Text("No data yet", bundle: .module).font(.headline)
            Text(kind.missingDataHint).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Big bold numbers with small bold units, like "7 h 50 min" or "52 bpm".
private struct ValueText: View {
    let value: String
    let unit: String
    var numberFont: Font = Self.numberFont

    static let numberFont = Font.system(.title, weight: .bold)
    private static let unitFont = Font.subheadline.weight(.semibold)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(Self.runs(value).enumerated()), id: \.offset) { _, run in
                Text(run.text).font(run.isNumber ? numberFont : Self.unitFont)
            }
            if !unit.isEmpty {
                Text("\u{2009}" + unit).font(Self.unitFont)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }

    /// Splits "7h 50m" into number and letter runs, with a thin space before each letter run.
    static func runs(_ value: String) -> [(text: String, isNumber: Bool)] {
        var runs: [(text: String, isNumber: Bool)] = []
        for character in value {
            let isNumber = character.isNumber || "+-−–.,:\u{00A0}\u{202F}".contains(character)
            if let last = runs.last, last.isNumber == isNumber {
                runs[runs.count - 1].text.append(character)
            } else {
                runs.append((text: (isNumber || runs.isEmpty ? "" : "\u{2009}") + String(character), isNumber: isNumber))
            }
        }
        return runs
    }
}

/// Extra content below the value or chart.
private struct CardDetailView: View {
    let detail: CardSnapshot.Detail
    let color: Color
    let day: Date?
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false

    var body: some View {
        switch detail {
        case .none:
            EmptyView()
        case .vitals(let vitals):
            HStack(spacing: 6) {
                // Each tile opens its vital's card; the rest of the card opens Health Status (#256).
                ForEach(vitals, id: \.name) { vital in
                    NavigationLink(value: MetricRoute(kind: vital.card, day: day)) { VitalChip(vital: vital) }
                        .buttonStyle(.plain)
                }
            }
        case .sleepStages(let stages):
            SleepStagesBar(stages: stages, color: color)
        case .workout(let workout):
            WorkoutStats(workout: workout, color: color)
        case .days(let days):
            DaysGrid(days: days)
        case .sports(let sports):
            SportBars(sports: sports)
        case .rows(let rows):
            VStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.label).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(row.value).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(row.rating?.text(colorBlind: colorBlind) ?? .primary)
                    }
                    .font(.caption)
                    .lineLimit(1)
                }
            }
        case .stats(let stats):
            // Equal columns, so a long label shrinks inside its share instead of crowding its neighbours.
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stat.value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        Text(stat.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// A vital's tile, filled green, yellow or red by its rating, like the calendar's days. Vitals still
/// calibrating or without data stay grey.
private struct VitalChip: View {
    let vital: VitalStatus
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false

    var body: some View {
        Text(vital.name)
            .font(.caption.weight(vital.rating == nil ? .regular : .semibold))
            .foregroundStyle(vital.rating?.foreground(colorBlind: colorBlind) ?? .secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            // Five abbreviations share one row; past this size they'd be cut, so a long press shows
            // the name enlarged instead (#266).
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityShowsLargeContentViewer()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(vital.rating?.fill(colorBlind: colorBlind) ?? Color(.tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(vital.name): \(stateLabel)", bundle: .module))
            .accessibilityHint(Text("Opens \(vital.card.title)", bundle: .module))
    }

    private var stateLabel: String {
        switch (vital.state, vital.rating) {
        case (.calibrating, _): String(localized: "calibrating", bundle: .module)
        case (.noData, _): String(localized: "no data", bundle: .module)
        case (_, .fair): String(localized: "slightly out of range", bundle: .module)
        case (_, .poor): String(localized: "well out of range", bundle: .module)
        case (.outOfRange, _): String(localized: "out of range", bundle: .module)
        default: String(localized: "in range", bundle: .module)
        }
    }
}

private struct SleepStagesBar: View {
    let stages: [SleepStage: TimeInterval]
    let color: Color

    var body: some View {
        let total = max(SleepStage.chartOrder.reduce(0) { $0 + (stages[$1] ?? 0) }, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(SleepStage.chartOrder, id: \.self) { stage in
                        let share = (stages[stage] ?? 0) / total
                        if share > 0 {
                            stage.color
                                .frame(width: max(proxy.size.width * share - 2, 2))
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 8)
            // Longer stage names in some languages don't fit one row; two rows keep every name whole.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(SleepStage.chartOrder, id: \.self) { legendItem($0) }
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                    let order = SleepStage.chartOrder
                    ForEach(Array(stride(from: 0, to: order.count, by: 2)), id: \.self) { i in
                        GridRow {
                            legendItem(order[i])
                            if i + 1 < order.count { legendItem(order[i + 1]) }
                        }
                    }
                }
            }
        }
        .opacity(stages.isEmpty ? 0 : 1)
    }

    private func legendItem(_ stage: SleepStage) -> some View {
        HStack(spacing: 4) {
            Circle().fill(stage.color).frame(width: 7, height: 7)
            Text("\(stage.title) \(DurationText.hoursMinutes(stages[stage] ?? 0))", bundle: .module)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// A sport's icon in its color, like Suunto's Latest activity; it leads Last Workout's title row and the Sports rows.
private struct SportIcon: View {
    let symbol: String
    var font: Font = .body
    var diameter: CGFloat = 36

    var body: some View {
        let sportColor = WorkoutColors.color(symbol: symbol)
        Image(systemName: symbol)
            .font(font)
            .foregroundStyle(sportColor)
            .frame(width: diameter, height: diameter)
            .background(sportColor.opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A row per sport: icon, name, a bar against the longest row, and time. The bars have no track, which would suggest
/// a goal. At accessibility sizes the bar moves below the text, so names and times keep the card's width.
private struct SportBars: View {
    let sports: [WorkoutDay.Sport]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 24

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sports, id: \.name) { sport in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            icon(sport)
                            name(sport)
                            Spacer(minLength: 4)
                            time(sport)
                        }
                        bar(sport)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                ForEach(sports, id: \.name) { sport in
                    GridRow {
                        icon(sport)
                        // A long name takes room from the bars rather than ending in "…".
                        name(sport).lineLimit(1).layoutPriority(1)
                        bar(sport).frame(minWidth: 40)
                        time(sport).gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func icon(_ sport: WorkoutDay.Sport) -> some View {
        SportIcon(symbol: sport.symbol, font: .caption, diameter: iconSize)
    }

    private func name(_ sport: WorkoutDay.Sport) -> some View {
        Text(sport.name).font(.caption)
    }

    private func time(_ sport: WorkoutDay.Sport) -> some View {
        Text(DurationText.hoursMinutes(sport.minutes * 60)).font(.caption.weight(.semibold)).monospacedDigit().fixedSize()
    }

    private func bar(_ sport: WorkoutDay.Sport) -> some View {
        let longest = max(sports.map(\.minutes).max() ?? 0, .leastNonzeroMagnitude)
        return GeometryReader { proxy in
            Capsule().fill(WorkoutColors.color(symbol: sport.symbol))
                // Never narrower than a dot, so a short sport still shows its color.
                .frame(width: max(proxy.size.width * sport.minutes / longest, 8))
        }
        .frame(height: 8)
    }
}

/// Labelled stats in equal columns, like Suunto's Latest activity. A stat Apple Health doesn't have
/// shows a dash, so the columns don't shift between workouts.
private struct WorkoutStats: View {
    let workout: WorkoutSummary
    let color: Color

    var body: some View {
        let whole = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        HStack(alignment: .top, spacing: 8) {
            stat(Text("Duration", bundle: .module), DurationText.hoursMinutes(workout.duration))
            stat(Text("Calories", bundle: .module), workout.energyKcal.map { String(localized: "\($0.formatted(whole)) kcal", bundle: .module) })
            stat(Text("Avg Heart Rate", bundle: .module), workout.averageHeartRate.map { String(localized: "\($0.formatted(whole)) bpm", bundle: .module) })
        }
    }

    private func stat(_ label: Text, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            label.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value ?? "–").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The last 30 days as a calendar: weekday columns, one dot per day split into a slice per sport by
/// minutes, bigger dots for longer days, today ringed. A legend names the sports, most days first.
private struct DaysGrid: View {
    let days: [WorkoutDay]
    @State private var width: CGFloat = 0

    /// Day columns no wider than on the largest iPhone keep the base size; wider ones, as on iPad,
    /// scale the whole grid up so the dots don't sit far apart.
    private var scale: CGFloat { max(1, width / 7 / 56) }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let first = calendar.dayStart(byAdding: -(days.count - 1), to: today)
        let leadingBlanks = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let cells: [WorkoutDay?] = Array(repeating: nil, count: leadingBlanks) + days.map { $0 }
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        let header = (0..<7).map { letters[(calendar.firstWeekday - 1 + $0) % 7] }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

        VStack(spacing: 4) {
            // The header is a separate grid: sharing one ForEach id space with the days would drop days.
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(header.enumerated()), id: \.offset) { _, letter in
                    Text(letter).font(.caption2).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: columns, spacing: 6 * scale) {
                ForEach(Array(cells.enumerated()), id: \.offset) { index, day in
                    ZStack {
                        if let day {
                            SportPie(day: day, diameter: SportPie.diameter(day.minutes) * scale)
                        }
                        if index == cells.count - 1 {
                            Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5).frame(width: 30 * scale, height: 30 * scale)
                        }
                    }
                    .frame(height: 30 * scale)
                }
            }
            HStack(spacing: 12) {
                ForEach(WorkoutDay.topSports(days, limit: 4), id: \.name) { sport in
                    HStack(spacing: 4) {
                        Circle().fill(WorkoutColors.color(symbol: sport.symbol)).frame(width: 8, height: 8)
                        Text(sport.name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(days.filter { $0.minutes > 0 }.count) active days in the last 30 days", bundle: .module))
    }
}

/// A day's dot: one slice per sport, sized by its minutes, longest first from 12 o'clock. A rest day is a
/// small grey dot.
struct SportPie: View {
    let day: WorkoutDay
    let diameter: CGFloat

    /// A day's dot size: bigger for longer days, the rest-day dot without workouts.
    static func diameter(_ minutes: Double) -> CGFloat {
        minutes <= 0 ? 6 : min(12 + CGFloat(minutes) / 6, 26)
    }

    var body: some View {
        let total = max(day.minutes, .leastNonzeroMagnitude)
        let starts = day.sports.indices.map { index in day.sports[..<index].reduce(0) { $0 + $1.minutes } / total }
        ZStack {
            if day.sports.isEmpty {
                Circle().fill(Color(.tertiarySystemFill))
            }
            ForEach(day.sports.indices, id: \.self) { index in
                // A stroke half the diameter wide, on a circle half the size, fills the pie slice.
                Circle()
                    .trim(from: starts[index], to: starts[index] + day.sports[index].minutes / total)
                    .stroke(WorkoutColors.color(symbol: day.sports[index].symbol), lineWidth: diameter / 2)
                    .frame(width: diameter / 2, height: diameter / 2)
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// One color per sport, keyed by the workout symbol Apple Health workouts are stored with.
enum WorkoutColors {
    static func color(symbol: String?) -> Color {
        switch symbol {
        case "figure.run": .orange
        case "figure.walk": .yellow
        case "figure.hiking": .brown
        case "figure.outdoor.cycle": .purple
        case "figure.pool.swim": .blue
        case "figure.strengthtraining.traditional": .red
        case "figure.highintensity.intervaltraining": .pink
        case "figure.yoga": .mint
        case "figure.rower": .cyan
        case "figure.elliptical": .indigo
        case "figure.skiing.downhill": .teal
        default: .gray
        }
    }
}

#Preview("Cards") {
    let builder = SnapshotBuilder(source: SampleDataSource())
    ScrollView {
        VStack(spacing: 12) {
            ForEach([CardKind.healthStatus, .sleepStages, .lastWorkout, .last30Days]) { kind in
                PreviewCard(kind: kind, builder: builder)
            }
            HStack(spacing: 12) {
                PreviewCard(kind: .hrvStatus, builder: builder)
                PreviewCard(kind: .steps, builder: builder)
            }
        }
        .padding()
    }
    .background(Color(.systemGroupedBackground))
}

private struct PreviewCard: View {
    let kind: CardKind
    let builder: SnapshotBuilder
    @State private var snapshot: CardSnapshot?

    var body: some View {
        CardView(kind: kind, snapshot: snapshot)
            .task { snapshot = try? await builder.snapshot(for: kind) }
    }
}

/// A card that opens its detail screen when tapped. Workouts Calendar opens the calendar instead, and a
/// workout card opens that workout.
struct CardLink: View {
    let kind: CardKind
    let snapshot: CardSnapshot?
    /// The day the card shows; nil for today.
    var day: Date?
    /// See `CardView`.
    var loadFailed = false
    @Environment(\.openCalendar) private var openCalendar

    var body: some View {
        if kind.opensCalendar {
            Button { openCalendar(kind.calendarMetric) } label: { CardView(kind: kind, snapshot: snapshot, loadFailed: loadFailed) }
                .buttonStyle(.plain)
        } else if case .workout(let workout) = snapshot?.detail {
            NavigationLink(value: WorkoutRoute(workout: workout)) { CardView(kind: kind, snapshot: snapshot, day: day) }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: MetricRoute(kind: kind, day: day)) {
                CardView(kind: kind, snapshot: snapshot, day: day, loadFailed: loadFailed)
            }
            .buttonStyle(.plain)
        }
    }
}
#endif
