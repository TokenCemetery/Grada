import Foundation
import GradaData

nonisolated extension HealthImporter.SourceName {
    var text: String {
        switch self {
        case .named(let name): name
        case .fitFiles: String(localized: "FIT Files")
        }
    }
}
