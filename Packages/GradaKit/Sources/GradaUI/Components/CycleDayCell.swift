#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// Cycle colours: a period day's fill, a likely next period's dashed ring, likely ovulation's ring, and the wrist
/// temperature line.
enum CycleColors {
    static let period = Color.pink
    static let ovulation = Color.indigo
    static let temperature = Color.orange
    static let predictedStroke = StrokeStyle(lineWidth: 1.5, dash: [3, 2])
}

/// A Cycle day: the date over its cycle day, on a pink circle for a period day, stronger for heavier flow. A ring
/// marks likely ovulation, a dashed ring a likely next-period day.
struct CycleDayCell: View {
    let day: Date
    let flow: FlowDay.Flow?
    let cycleDay: Int?
    let isOvulation: Bool
    let isPredicted: Bool
    let isToday: Bool
    let isFuture: Bool
    let isSelected: Bool

    private let size: CGFloat = 38
    private var isPeriod: Bool { flow?.isBleeding == true }

    var body: some View {
        VStack(spacing: 0) {
            Text("\(Calendar.current.component(.day, from: day))", bundle: .module)
                .font(.footnote.weight(isToday ? .bold : .regular))
                .monospacedDigit()
            Text(cycleDay.map { "\($0)" } ?? " ", bundle: .module)
                .font(.system(size: 8))
                .monospacedDigit()
                .opacity(0.8)
        }
        .foregroundStyle(isPeriod ? .white : isFuture ? .secondary : .primary)
        .frame(width: size, height: size)
        .background {
            if isPeriod {
                Circle().fill(CycleColors.period.opacity(opacity))
            } else if isPredicted {
                Circle().strokeBorder(CycleColors.period, style: CycleColors.predictedStroke)
            }
            if isOvulation { Circle().strokeBorder(CycleColors.ovulation, lineWidth: 2) }
        }
        .overlay {
            if isToday {
                Circle().strokeBorder(.primary, lineWidth: 2).padding(-4)
            } else if isSelected {
                Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isFuture ? [] : .isButton)
    }

    private var opacity: Double {
        switch flow {
        case .light: 0.55
        case .medium, .unspecified: 0.8
        default: 1
        }
    }

    private var accessibilityText: String {
        var parts = [day.formatted(date: .complete, time: .omitted)]
        if let flow, flow.isBleeding { parts.append(flow.title) }
        if let cycleDay { parts.append(String(localized: "Cycle day \(cycleDay)", bundle: .module)) }
        if isOvulation { parts.append(String(localized: "Likely ovulation", bundle: .module)) }
        if isPredicted { parts.append(String(localized: "Likely next period", bundle: .module)) }
        return parts.joined(separator: ", ")
    }
}
#endif
