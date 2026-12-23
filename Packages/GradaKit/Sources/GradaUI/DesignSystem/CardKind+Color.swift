#if os(iOS)
import GradaDesign
import GradaDomain
import SwiftUI

nonisolated extension CardCategory {
    var color: Color { tint.color }
}
#endif
