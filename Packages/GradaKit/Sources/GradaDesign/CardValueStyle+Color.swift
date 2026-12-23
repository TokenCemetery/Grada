#if os(iOS)
import GradaDomain
import SwiftUI
import UIKit

nonisolated extension Color {
    /// Green for text. System green is 2.2:1 on a light card, under the 3:1 large text needs, so light mode uses
    /// its Increase Contrast shade (4.4:1); dark mode keeps system green, already 8:1 on a dark card (#265).
    public static let goodText = readable(.systemGreen, light: UIColor(red: 0x24 / 255, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1))
    /// Orange for text, for the same reason: system orange is 2.2:1 on a light card, this shade 4.6:1, enough for
    /// small text too. It keeps orange's hue, so a fair value still looks unlike a poor, red one (#265).
    public static let warningText = readable(.systemOrange, light: UIColor(red: 0xB8 / 255, green: 0x5C / 255, blue: 0x00 / 255, alpha: 1))

    private static func readable(_ system: UIColor, light: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? system.resolvedColor(with: $0) : light })
    }
}

nonisolated extension DayRating {
    /// A card value in this rating's color. Yellow text is unreadable on a light card, so fair is orange; green and
    /// orange take their readable text shades.
    public func text(colorBlind: Bool) -> Color {
        switch (self, colorBlind) {
        case (.good, false): .goodText
        case (.fair, _): .warningText
        case (.poor, false): .red
        case (.good, true): .blue
        case (.poor, true): .primary
        }
    }
}

nonisolated extension CardValueStyle {
    public func color(colorBlind: Bool) -> Color {
        switch self {
        case .plain: .primary
        case .rated(let rating): rating.text(colorBlind: colorBlind)
        case .good: .goodText
        case .warning: .warningText
        }
    }
}

nonisolated extension CardTint {
    public var color: Color {
        switch self {
        case .green: .green
        case .indigo: .indigo
        case .red: .red
        case .orange: .orange
        case .teal: .teal
        case .purple: .purple
        }
    }
}
#endif
