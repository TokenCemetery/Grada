#if os(iOS)
import GradaDesign
import GradaDomain
import GradaPresentation
import SwiftUI

/// Home's circles for load (Strain), Resources and sleep, every one opening its own detail screen (#300).
struct OverallStatusCard: View {
    let states: [CardID: LoadState<CardSnapshot>]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The columns have no room for accessibility text sizes, so the circles stack with their names beside them.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        TopCardFrame(card: .overallStatus, loadFailed: TopCard.overallStatus.cards.contains { states[$0]?.isFailed == true }) {
            layout {
                ForEach(TopCard.overallStatus.cards) { card in
                    NavigationLink(value: MetricRoute(kind: card.kind, day: nil)) {
                        StatusCircleView(kind: card.kind, state: states[card] ?? .loading, isStacked: isStacked)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("overallStatus.\(card.kind.statusIdentifier)")
                }
            }
        }
    }
}

private struct StatusCircleView: View {
    let kind: CardKind
    let state: LoadState<CardSnapshot>
    let isStacked: Bool

    private static let lineWidth: CGFloat = 7

    private var snapshot: CardSnapshot? { state.value }
    private var circle: StatusCircle? { snapshot.map { StatusCircle(kind: kind, snapshot: $0) } }

    /// Of the ring and the number in it: the metric's card group color, as in My Day, in the shades that are readable
    /// as text.
    private var color: Color {
        switch kind.category.tint {
        case .green: .goodText
        case .orange: .warningText
        default: kind.category.color
        }
    }

    var body: some View {
        let layout = isStacked ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            ring
                .frame(maxWidth: isStacked ? 104 : 80)
                .aspectRatio(1, contentMode: .fit)
            Text(kind.statusTitle).font(.caption.weight(.semibold)).lineLimit(isStacked ? nil : 1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: isStacked ? .leading : .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.statusTitle)
        .accessibilityValue(state.isFailed ? .loadFailed : Text([circle?.spoken, snapshot?.period].compactMap { $0 }.joined(separator: ", ")))
    }

    private var gaugeSymbol: String? { kind == .strain ? nil : kind.statusSymbol }

    private var ring: some View {
        // Resources and Sleep Score end at 100, so they're open gauges with an icon in the gap. Load can pass
        // 100%, so it's a closed ring.
        let isGauge = gaugeSymbol != nil
        let span = isGauge ? 0.75 : 1.0
        let start = Angle.degrees(isGauge ? 135 : -90)
        let style = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
        return ZStack {
            Circle().trim(from: 0, to: span).stroke(Color(.tertiarySystemFill), style: style).rotationEffect(start)
            // A round cap would draw a dot at zero.
            if let fill = circle?.fill, fill > 0 {
                Circle().trim(from: 0, to: span * fill).stroke(color, style: style).rotationEffect(start)
            }
            center.padding(Self.lineWidth + 3)
        }
        .overlay(alignment: .bottom) {
            if let gaugeSymbol { Image(systemName: gaugeSymbol).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(Self.lineWidth / 2)
    }

    @ViewBuilder
    private var center: some View {
        switch circle?.center {
        case .text(let text)?:
            Text(text).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(circle?.fill == nil ? .primary : color)
        case .learning(let progress)?:
            VStack(spacing: 0) {
                Image(systemName: "hourglass").font(.caption).foregroundStyle(.secondary)
                if let progress { Text(progress).font(.subheadline.weight(.semibold)).monospacedDigit() }
            }
            .minimumScaleFactor(0.5)
        case nil:
            if state.isFailed { LoadFailedSymbol() } else { ProgressView() }
        }
    }
}

#Preview {
    @Previewable @State var model = HomeModel(source: SampleDataSource())
    NavigationStack {
        OverallStatusCard(states: model.states).padding()
    }
    .task { await model.reload(TopCard.overallStatus.cards, goals: GoalHistory()) }
}
#endif
