import Foundation
import GradaDomain

nonisolated extension HealthSourceName {
    public var text: String {
        switch self {
        case .named(let name): name
        case .fitFiles: String(localized: "FIT Files", bundle: .module)
        }
    }
}
