#if os(iOS)
import GradaPresentation
import SwiftUI

extension Appearance {
    /// Nil follows the system setting.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
#endif
