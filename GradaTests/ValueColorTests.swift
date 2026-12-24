import SwiftUI
import Testing
import UIKit
@testable import GradaDesign
@testable import GradaDomain

/// Card values and status words are text in the rating's color, so they must stay readable on the card (#265).
struct ValueColorTests {
    /// WCAG's minimum for large text; card values and status words are large.
    private let minimum = 3.0

    private static let styles: [UIUserInterfaceStyle] = [.light, .dark]

    @Test(arguments: styles)
    func ratingTextIsReadableOnACard(style: UIUserInterfaceStyle) {
        for colorBlind in [false, true] {
            for rating in DayRating.allCases {
                let ratio = contrast(rating.text(colorBlind: colorBlind), style: style)
                #expect(ratio >= minimum, "\(rating) (color-blind \(colorBlind)) is \(ratio):1 in \(style == .dark ? "dark" : "light") mode")
            }
        }
    }

    @Test(arguments: styles)
    func toneTextIsReadableOnACard(style: UIUserInterfaceStyle) {
        for valueStyle in [CardValueStyle.good, .warning] {
            let ratio = contrast(valueStyle.color(colorBlind: false), style: style)
            #expect(ratio >= minimum, "\(valueStyle) is \(ratio):1 in \(style == .dark ? "dark" : "light") mode")
        }
    }

    /// Dark mode keeps the system colors.
    @Test func darkModeKeepsSystemColors() {
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        #expect(UIColor(Color.goodText).resolvedColor(with: dark) == UIColor.systemGreen.resolvedColor(with: dark))
        #expect(UIColor(Color.warningText).resolvedColor(with: dark) == UIColor.systemOrange.resolvedColor(with: dark))
    }

    /// Against the cards' background, `secondarySystemGroupedBackground`.
    private func contrast(_ color: Color, style: UIUserInterfaceStyle) -> Double {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let text = luminance(UIColor(color).resolvedColor(with: traits))
        let card = luminance(UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits))
        return (max(text, card) + 0.05) / (min(text, card) + 0.05)
    }

    private func luminance(_ color: UIColor) -> Double {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
