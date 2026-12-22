import SwiftUI

/// Home's nested rings for load (Strain), Resources and sleep, outermost first, with a legend that adds vitals. The
/// rings show the day's shape; every legend row opens its metric (#301).
struct DayProgressCard: View {
    let snapshots: [CardID: CardSnapshot]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility text sizes the legend needs the full width, so it moves below the rings.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
        TopCardFrame(card: .dayProgress) {
            layout {
                DayRings(circles: TopCard.dayProgress.cards.filter { $0.kind.ringColor != nil }.map { card in
                    (card.kind, snapshots[card].map { StatusCircle(kind: card.kind, snapshot: $0) })
                })
                .frame(width: 144, height: 144)
                VStack(spacing: 0) {
                    ForEach(TopCard.dayProgress.cards) { card in
                        NavigationLink(value: MetricRoute(kind: card.kind, day: nil)) {
                            LegendRow(kind: card.kind, snapshot: snapshots[card])
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("dayProgress.\(card.kind.statusIdentifier)")
                    }
                }
                // On iPad, values would otherwise sit far from their names.
                .frame(maxWidth: isStacked ? .infinity : 320)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private extension CardKind {
    /// The metric's card group color, so a ring matches its card's icon; ratings only color the legend's values.
    /// Nil has no ring.
    var ringColor: Color? {
        switch self {
        case .strain, .resources, .sleepScore: category.color
        default: nil
        }
    }
}

private struct LegendRow: View {
    let kind: CardKind
    let snapshot: CardSnapshot?
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false

    var body: some View {
        let circle = snapshot.map { StatusCircle(kind: kind, snapshot: $0) }
        HStack(spacing: 8) {
            // The same icon starts the metric's ring, so rings and rows match without color.
            Image(systemName: kind.statusSymbol)
                .font(.footnote)
                .foregroundStyle(kind.ringColor ?? .secondary)
                .frame(minWidth: 20)
            Text(kind.statusTitle).font(.subheadline)
            Spacer(minLength: 4)
            if let circle {
                Text(circle.legend)
                    .font(circle.fill == nil ? .subheadline : .headline)
                    .foregroundStyle(circle.fill == nil ? .secondary : circle.rating?.text(colorBlind: colorBlind) ?? .primary)
                    .monospacedDigit()
            } else {
                ProgressView()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.statusTitle)
        .accessibilityValue([circle?.spoken, snapshot?.period].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Decorative for VoiceOver: the legend says the same in words.
private struct DayRings: View {
    let circles: [(kind: CardKind, circle: StatusCircle?)]

    private static let lineWidth: CGFloat = 17
    private static let gap: CGFloat = 3

    var body: some View {
        ZStack {
            ForEach(Array(circles.enumerated()), id: \.offset) { index, entry in
                DayRing(progress: entry.circle?.progress, symbol: entry.kind.statusSymbol,
                        color: entry.kind.ringColor ?? .secondary,
                        // White is hard to read on orange and green.
                        symbolColor: entry.kind == .sleepScore ? .white : .black, lineWidth: Self.lineWidth)
                    .padding(CGFloat(index) * (Self.lineWidth + Self.gap))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DayRing: View {
    /// 1 closes the ring; more laps over its start. Nil leaves the track empty.
    let progress: Double?
    let symbol: String
    let color: Color
    /// The icon's color on the drawn ring.
    let symbolColor: Color
    let lineWidth: CGFloat

    var body: some View {
        let progress = max(progress ?? 0, 0)
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        GeometryReader { proxy in
            let radius = (proxy.size.width - lineWidth) / 2
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
                if progress > 0 {
                    Circle().trim(from: 0, to: min(progress, 1)).stroke(color, style: style).rotationEffect(.degrees(-90))
                }
                if progress > 1 {
                    // Past a full lap, the end's shadow falls on the ring ahead of it; a short piece of ring behind
                    // the end covers the shadow there.
                    let end = progress.truncatingRemainder(dividingBy: 1)
                    Group {
                        Circle().fill(color).frame(width: lineWidth, height: lineWidth)
                            .shadow(color: .black.opacity(0.45), radius: 2, x: 3)
                            .offset(y: -radius)
                        Circle().trim(from: 0.92, to: 1).stroke(color, style: StrokeStyle(lineWidth: lineWidth))
                            .rotationEffect(.degrees(-90))
                    }
                    .rotationEffect(.degrees(end * 360))
                }
                Image(systemName: symbol)
                    .font(.system(size: lineWidth * 0.55, weight: .bold))
                    .foregroundStyle(progress > 0 ? symbolColor : color)
                    .offset(y: -radius)
            }
            .padding(lineWidth / 2)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

#Preview {
    @Previewable @State var model = HomeModel(source: SampleDataSource())
    NavigationStack {
        DayProgressCard(snapshots: model.snapshots).padding()
    }
    .task { await model.reload(TopCard.dayProgress.cards, goals: GoalHistory()) }
}
