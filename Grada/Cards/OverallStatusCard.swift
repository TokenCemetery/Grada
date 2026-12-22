import SwiftUI

/// Home's alternative to Health Status: a circle each for load (Strain), Resources, sleep and vitals, every one opening
/// its own detail screen (#300).
struct OverallStatusCard: View {
    let snapshots: [CardID: CardSnapshot]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Four columns have no room for accessibility text sizes, so the circles stack with their names beside them.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(TopCard.overallStatus.title).font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Image(systemName: TopCard.overallStatus.symbol).foregroundStyle(CardCategory.status.color)
                    .accessibilityHidden(true)
            }
            layout {
                ForEach(TopCard.overallStatus.cards) { card in
                    NavigationLink(value: MetricRoute(kind: card.kind, day: nil)) {
                        StatusCircleView(kind: card.kind, snapshot: snapshots[card], isStacked: isStacked)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("overallStatus.\(Self.identifier(card.kind))")
                }
            }
        }
        .padding(CardView.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Fixed names for UI tests, whatever the language.
    private static func identifier(_ kind: CardKind) -> String {
        switch kind {
        case .strain: "Strain"
        case .resources: "Resources"
        case .sleepScore: "Sleep"
        default: "Vitals"
        }
    }
}

private struct StatusCircleView: View {
    let kind: CardKind
    let snapshot: CardSnapshot?
    let isStacked: Bool
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false

    private static let lineWidth: CGFloat = 7

    private var circle: StatusCircle? { snapshot.map { StatusCircle(kind: kind, snapshot: $0) } }

    private var title: String {
        switch kind {
        case .strain: String(localized: "Load", comment: "Overall Status circle: today's training load as a share of an average day")
        case .sleepScore: String(localized: "Sleep")
        case .healthStatus: String(localized: "Vitals", comment: "Overall Status circle: last night's vitals against their normal range")
        default: kind.title
        }
    }

    /// Strain's own orange would read as a warning, so its unrated ring is teal, which no rating uses.
    private var color: Color { circle?.rating?.text(colorBlind: colorBlind) ?? .teal }

    var body: some View {
        let layout = isStacked ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            ring
                .frame(maxWidth: isStacked ? 104 : 88)
                .aspectRatio(1, contentMode: .fit)
            Text(title).font(.caption.weight(.semibold)).lineLimit(isStacked ? 2 : 1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: isStacked ? .leading : .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([circle?.spoken, snapshot?.period].compactMap { $0 }.joined(separator: ", "))
    }

    private var gaugeSymbol: String? {
        switch kind {
        case .resources: "bolt.fill"
        case .sleepScore: "moon.fill"
        case .healthStatus: "heart.fill"
        default: nil
        }
    }

    private var ring: some View {
        // Resources, Sleep Score and vitals end at 100, so they're open gauges with an icon in the gap. Load can pass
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
        case .learning(let progress)?:
            VStack(spacing: 0) {
                Image(systemName: "hourglass").font(.caption).foregroundStyle(.secondary)
                if let progress { Text(progress).font(.subheadline.weight(.semibold)).monospacedDigit() }
            }
            .minimumScaleFactor(0.5)
        case nil:
            ProgressView()
        }
    }
}

#Preview {
    @Previewable @State var model = HomeModel(source: SampleDataSource())
    NavigationStack {
        OverallStatusCard(snapshots: model.snapshots).padding()
    }
    .task { await model.reload(TopCard.overallStatus.cards, goals: GoalHistory()) }
}
