import Foundation
import GradaDomain

nonisolated extension HealthSourceName {
    var text: String {
        switch self {
        case .named(let name): name
        case .fitFiles: String(localized: "FIT Files")
        }
    }
}
