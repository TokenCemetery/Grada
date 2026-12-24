#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// The month holding `day`: each metric's average and how it changed from the month before.
struct MonthSummaryView: View {
    let day: Date
    @Environment(\.healthSource) private var healthSource
    @Environment(\.healthImports) private var imports
    @State private var summary: MonthSummary?

    private let calendar = Calendar.current
    private var month: Date { calendar.dateInterval(of: .month, for: day)!.start }
    private var previousName: String {
        calendar.date(byAdding: .month, value: -1, to: month)!.formatted(.dateTime.month(.wide))
    }
    private var isCurrent: Bool { calendar.isDate(month, equalTo: .now, toGranularity: .month) }

    var body: some View {
        List {
            Section {
                if let summary {
                    ForEach(summary.rows, id: \.metric) { row($0) }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text(subtitle).textCase(nil)
            } footer: {
                Text("A change shows only when it's bigger than a fifth of how much your days vary. A month needs 14 days with data (VO₂ max: 2 readings).", bundle: .module)
            }
        }
        .navigationTitle(month.formatted(.dateTime.month(.wide).year()))
        .task(id: imports.revision) {
            summary = try? await MonthSummary.load(month: month, source: healthSource, calendar: calendar)
        }
    }

    private var subtitle: String {
        guard isCurrent else { return String(localized: "Compared with \(previousName)", bundle: .module) }
        let days = calendar.component(.day, from: .now)
        return days == 1 ? String(localized: "So far · 1 day · compared with \(previousName)", bundle: .module)
            : String(localized: "So far · \(days) days · compared with \(previousName)", bundle: .module)
    }

    private func row(_ row: MonthSummary.Row) -> some View {
        let card = row.metric.card
        return HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                    Text(per(row)).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: card.symbol).foregroundStyle(card.category.color)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.average.map { value($0, row.metric) } ?? "—").font(.body.weight(.semibold))
                Text(change(row)).font(.caption).foregroundStyle(changeColor(row))
            }
            .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    /// What the average is per.
    private func per(_ row: MonthSummary.Row) -> String {
        switch row.metric {
        case .steps: String(localized: "a day", bundle: .module)
        case .exercise: String(localized: "a week", bundle: .module)
        case .restingHeartRate: String(localized: "average", bundle: .module, comment: "Month summary: the value shown is an average")
        case .hrv: String(localized: "overnight average", bundle: .module)
        case .sleep: String(localized: "a night", bundle: .module)
        case .vo2Max: row.days == 1 ? String(localized: "average of 1 reading", bundle: .module)
            : String(localized: "average of \(row.days) readings", bundle: .module)
        }
    }

    private func change(_ row: MonthSummary.Row) -> String {
        if row.average == nil {
            let needed = row.metric.minimumDays
            return row.metric == .vo2Max ? String(localized: "\(row.days) of \(needed) readings needed", bundle: .module)
                : String(localized: "\(row.days) of \(needed) days needed", bundle: .module)
        }
        guard let previous = row.previous else { return String(localized: "Not enough data in \(previousName)", bundle: .module) }
        switch row.change {
        case .unknown: return ""
        case .steady: return String(localized: "About the same", bundle: .module)
        case .changed(let difference):
            let arrow = difference > 0 ? "↑" : "↓"
            let change = value(abs(difference), row.metric, unit: false, fine: true)
            let from = value(previous, row.metric, unit: false)
            return String(localized: "\(arrow) \(change) from \(from)", bundle: .module)
        }
    }

    private func changeColor(_ row: MonthSummary.Row) -> Color {
        guard case .changed(let difference) = row.change, let higherIsBetter = row.metric.higherIsBetter else { return .secondary }
        return (difference > 0) == higherIsBetter ? .green : .orange
    }

    /// `fine` adds a decimal to a difference that would round to zero, since it's a real change (e.g. 0.4 bpm).
    private func value(_ value: Double, _ metric: MonthSummary.Metric, unit: Bool = true, fine: Bool = false) -> String {
        // The extra decimal sets `MonthSummary.Metric.resolution`, below which `MonthSummary.row` reads steady (#253).
        let decimals = metric.decimals ?? 0
        let shown = fine && (value * pow(10, Double(decimals))).rounded() == 0 ? decimals + 1 : decimals
        let number = value.formatted(.number.precision(.fractionLength(shown)))
        return switch metric {
        case .steps: number
        case .exercise: unit ? String(localized: "\(number) min", bundle: .module) : number
        case .restingHeartRate: unit ? String(localized: "\(number) bpm", bundle: .module) : number
        case .hrv: unit ? String(localized: "\(number) ms", bundle: .module) : number
        case .sleep: DurationText.hoursMinutes(value)
        case .vo2Max: number
        }
    }
}

#Preview {
    NavigationStack {
        MonthSummaryView(day: .now)
    }
    .environment(\.healthSource, SampleDataSource())
}
#endif
