import GradaPresentation
import SwiftUI
import WidgetKit

/// The Resources card as a battery in each widget size (#299). In Shared, so the app's tests can draw it.
struct EnergyWidgetView: View {
    enum Size: CaseIterable { case small, medium, circular, rectangular }

    let card: WidgetCard
    /// 0–100.
    let level: Double
    let size: Size
    var colorBlind = false

    private var color: Color { card.style.color(colorBlind: colorBlind) }
    private var text: String { (card.value ?? "") + card.unit }

    var body: some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.title)
            .accessibilityValue("\(text), \(card.period)")
    }

    @ViewBuilder
    private var content: some View {
        switch size {
        case .small:
            VStack(spacing: 6) {
                header
                EnergyGauge(level: level, text: text, color: color, lineWidth: 8, font: .title2.weight(.bold))
                period
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .medium:
            VStack(alignment: .leading, spacing: 2) {
                header
                period
                Spacer(minLength: 0)
                Text(text).font(.system(.title, weight: .bold)).foregroundStyle(color).lineLimit(1)
                EnergyBar(level: level, segments: 36, color: color).frame(height: 18)
                if let comparison = card.comparison {
                    Text(comparison).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                EnergyGauge(level: level, text: text, color: color, lineWidth: 5, font: .headline).padding(2)
            }
        case .rectangular:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill").widgetAccentable()
                    Text(card.title).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(text).monospacedDigit()
                }
                .font(.headline)
                EnergyBar(level: level, segments: 24, color: color).frame(height: 14)
                Text(card.period).font(.caption)
            }
            .lineLimit(1)
        }
    }

    private var header: some View {
        HStack {
            Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Image(systemName: card.symbol).foregroundStyle(card.tint.color)
        }
    }

    /// When the level was measured, as a widget can show it for hours.
    private var period: some View {
        Text(card.period).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// An open ring with a bolt in the gap, like Resources in Overall Status.
private struct EnergyGauge: View {
    let level: Double
    let text: String
    let color: Color
    let lineWidth: CGFloat
    let font: Font

    private static let span = 0.75

    var body: some View {
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        let fill = min(max(level / 100, 0), 1)
        ZStack {
            Circle().trim(from: 0, to: Self.span).stroke(.primary.opacity(0.15), style: style).rotationEffect(.degrees(135))
            // A round cap would draw a dot at zero.
            if fill > 0 {
                Circle().trim(from: 0, to: Self.span * fill).stroke(color, style: style).rotationEffect(.degrees(135))
                    .widgetAccentable()
            }
            Text(text).font(font).foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .padding(lineWidth + 2)
        }
        .overlay(alignment: .bottom) { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.secondary) }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A row of thin segments; the last lit one can be partly filled.
private struct EnergyBar: View {
    let level: Double
    let segments: Int
    let color: Color

    var body: some View {
        ZStack {
            row.foregroundStyle(.primary.opacity(0.15))
            row.foregroundStyle(color)
                .mask(alignment: .leading) {
                    GeometryReader { Rectangle().frame(width: $0.size.width * min(max(level / 100, 0), 1)) }
                }
                .widgetAccentable()
        }
    }

    private var row: some View {
        HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { _ in Capsule() }
        }
    }
}
