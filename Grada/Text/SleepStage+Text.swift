import Foundation
import GradaDomain

nonisolated extension SleepStage {
    var title: String {
        switch self {
        case .deep: String(localized: "Deep", comment: "Deep sleep stage")
        case .core: String(localized: "Core", comment: "Core sleep stage")
        case .rem: String(localized: "REM", comment: "REM sleep stage")
        case .awake: String(localized: "Awake", comment: "Awake time during sleep")
        }
    }
}
