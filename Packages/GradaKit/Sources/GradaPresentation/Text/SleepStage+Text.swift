import Foundation
import GradaDomain

nonisolated extension SleepStage {
    public var title: String {
        switch self {
        case .deep: String(localized: "Deep", bundle: .module, comment: "Deep sleep stage")
        case .core: String(localized: "Core", bundle: .module, comment: "Core sleep stage")
        case .rem: String(localized: "REM", bundle: .module, comment: "REM sleep stage")
        case .awake: String(localized: "Awake", bundle: .module, comment: "Awake time during sleep")
        }
    }
}
