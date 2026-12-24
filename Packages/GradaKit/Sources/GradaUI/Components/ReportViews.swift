#if os(iOS)
import GradaDesign
import GradaDomain
import GradaPresentation
import SwiftUI

/// Journal's reports: side by side where there's room (iPad), stacked otherwise. A `List` can't place
/// sections side by side, so each report draws its own grouped card inside one clear row.
struct ReportColumns: View {
    let morning: LoadState<DailyReport>
    let evening: LoadState<DailyReport>
    /// Reports for another day, shown while `day`'s load.
    var morningIsStale = false
    var eveningIsStale = false
    let day: Date
    let open: (MetricRoute) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if sizeClass == .regular {
            // Both cards stretch to the taller one, so the columns end together.
            HStack(alignment: .top, spacing: 20) {
                ReportCard(kind: .morning, report: morning, isStale: morningIsStale, day: day, open: open)
                ReportCard(kind: .evening, report: evening, isStale: eveningIsStale, day: day, open: open)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 24) {
                ReportCard(kind: .morning, report: morning, isStale: morningIsStale, day: day, open: open)
                ReportCard(kind: .evening, report: evening, isStale: eveningIsStale, day: day, open: open)
            }
        }
    }
}

/// A report: one row per card, each opening its detail screen.
struct ReportCard: View {
    let kind: DailyReport.Kind
    /// Placeholder rows stand in before the first load.
    let report: LoadState<DailyReport>
    /// Another day's report, dimmed while this day's loads, so the screen doesn't flash a spinner on every day change.
    var isStale = false
    let day: Date
    /// Opens a row's detail screen. Buttons, not navigation links: in a List row, every link's tap goes to the last.
    let open: (MetricRoute) -> Void
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var isLoading: Bool {
        if case .loading = report { true } else { isStale }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReportHeader(title: kind.title, isLoading: isLoading)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .opacity(isStale ? 0.4 : 1)
            .disabled(isStale)
            // The header's spinner says it's loading; another day's values would only mislead.
            .accessibilityHidden(isLoading)
            .animation(.default, value: isStale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder
    private var content: some View {
        switch report {
        case .loaded(let report):
            if report.hasData {
                let rows = kind.kinds.compactMap { card in
                    report.snapshots[card].flatMap { $0.value == nil ? nil : (card, $0) }
                }
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { Divider().padding(.leading, 56) }
                    row(rows[index].0, rows[index].1)
                }
            } else {
                // Only the morning report waits for data.
                note(Text(isToday ? String(localized: "Waiting for last night's sleep from Apple Health.", bundle: .module) : String(localized: "No sleep recorded that night.", bundle: .module)))
            }
        case .failed:
            note(.loadFailed)
        case .loading:
            ForEach(kind.kinds.indices, id: \.self) { index in
                if index > 0 { Divider().padding(.leading, 56) }
                placeholderRow(kind.kinds[index])
            }
            .redacted(reason: .placeholder)
        }
    }

    /// In place of the rows.
    private func note(_ text: Text) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(.secondary)
            // Asks for its full wrapped height, so the card's flexible frame inside a List row can't cut it
            // to one line ending in "Apple Heal…" (#284).
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
    }

    /// A row's shape before its values are in, so the report doesn't jump when they arrive.
    private func placeholderRow(_ kind: CardKind) -> some View {
        // Stacked at accessibility sizes, like the rows (`row(_:_:)`). There a loaded row can still grow, as its lines
        // wrap; at default sizes the heights match.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Label(kind.title, systemImage: kind.symbol)
            if !stacked { Spacer(minLength: 8) }
            VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                Text(verbatim: "00,000").font(.body.weight(.semibold))
                Text(verbatim: "Placeholder").font(.caption)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// Learning comparisons can wrap so the progress and status fit together. At accessibility sizes the value and
    /// its caption go under the card's name, as on Home's cards, and each line wraps in full rather than ending in "…"
    /// (#293).
    private func row(_ kind: CardKind, _ snapshot: CardSnapshot) -> some View {
        Button { open(MetricRoute(kind: kind, day: isToday ? nil : day)) } label: {
            HStack(alignment: .firstTextBaseline) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        title(kind)
                        VStack(alignment: .leading, spacing: 2) {
                            value(snapshot)
                            caption(snapshot)
                        }
                    }
                    // fixedSize: a List row would otherwise cut the wrapped lines.
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                } else {
                    title(kind).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        value(snapshot).lineLimit(1)
                        caption(snapshot).lineLimit(snapshot.isGoalLearning ? 2 : 1)
                    }
                    .minimumScaleFactor(0.8)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        // Several buttons share one List row; a non-default style keeps each its own tap target.
        .buttonStyle(.plain)
    }

    private func title(_ kind: CardKind) -> some View {
        Label {
            Text(kind.title)
        } icon: {
            Image(systemName: kind.symbol).foregroundStyle(kind.category.color)
        }
    }

    private func value(_ snapshot: CardSnapshot) -> some View {
        Text(snapshot.value ?? "").font(.body.weight(.semibold)).foregroundStyle(valueColor(snapshot))
    }

    private func caption(_ snapshot: CardSnapshot) -> some View {
        Text(snapshot.comparison ?? " ").font(.caption).foregroundStyle(.secondary)
    }

    /// Like the cards: the rating's color, else the tone's.
    private func valueColor(_ snapshot: CardSnapshot) -> Color {
        if let rating = snapshot.rating { return rating.text(colorBlind: colorBlind) }
        switch snapshot.tone {
        case .good: return .goodText
        case .warning: return .warningText
        case .neutral: return .primary
        }
    }
}

/// Journal's advice for now, above both reports and as wide as them on iPad (`ReportAdvice`).
struct RecommendationsView: View {
    let rows: [ReportAdvice.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReportHeader(title: String(localized: "Recommendations", bundle: .module))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { Divider().padding(.leading, 56) }
                    row(rows[index])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder
    private func row(_ row: ReportAdvice.Row) -> some View {
        switch row {
        case let .followUp(text, kind):
            NoteRow(text: text, symbol: kind == .morning ? "sun.max" : "moon.stars", color: .orange)
        case let .recommendation(recommendation, caption):
            RecommendationRow(recommendation: recommendation, caption: caption)
        case let .resources(text):
            NoteRow(text: text, symbol: CardKind.resources.symbol, color: .secondary)
        case let .tomorrow(text):
            NoteRow(text: text, symbol: "calendar", color: .secondary)
        }
    }
}

/// A line of text beside an icon: a follow-up or a look back or ahead.
private struct NoteRow: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            // Without fixedSize the list row cuts the text to two lines.
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct RecommendationRow: View {
    let recommendation: Recommendation
    /// A small heading above the text, e.g. "Today's Focus".
    var caption: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                if let caption {
                    Text(caption).font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).textCase(.uppercase)
                }
                Text(recommendation.text).font(.subheadline.weight(.semibold))
                Text(recommendation.reason).font(.caption).foregroundStyle(.secondary)
            }
            // Without fixedSize the row sometimes cuts the reason to one line.
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: recommendation.symbol).foregroundStyle(.orange)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A section title above a report card, like a grouped List's header.
private struct ReportHeader: View {
    let title: String
    var isLoading = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if isLoading { ProgressView().controlSize(.small) }
        }
        .padding(.leading, 20)
    }
}
#endif
