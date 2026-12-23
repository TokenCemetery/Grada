import Foundation
import GradaDomain

nonisolated extension FlowDay.Flow {
    public var title: String {
        switch self {
        case .unspecified: String(localized: "cycle.period", defaultValue: "Period", bundle: .module, comment: "Menstrual period, logged without an amount of flow")
        case .light: String(localized: "Light flow", bundle: .module)
        case .medium: String(localized: "Medium flow", bundle: .module)
        case .heavy: String(localized: "Heavy flow", bundle: .module)
        case .none: String(localized: "No flow", bundle: .module)
        }
    }
}

nonisolated extension CycleSign.OvulationTest {
    public var title: String {
        switch self {
        case .negative: String(localized: "ovulationTest.negative", defaultValue: "Negative", bundle: .module, comment: "Ovulation test result")
        case .luteinizingHormoneSurge: String(localized: "ovulationTest.lhSurge", defaultValue: "LH surge", bundle: .module, comment: "Ovulation test result: luteinizing hormone surge, i.e. positive")
        case .indeterminate: String(localized: "ovulationTest.indeterminate", defaultValue: "Indeterminate", bundle: .module, comment: "Ovulation test result")
        case .estrogenSurge: String(localized: "ovulationTest.estrogenSurge", defaultValue: "Estrogen surge", bundle: .module, comment: "Ovulation test result")
        }
    }
}

nonisolated extension CycleSign.CervicalMucus {
    public var title: String {
        switch self {
        case .dry: String(localized: "mucus.dry", defaultValue: "Dry", bundle: .module, comment: "Cervical mucus quality")
        case .sticky: String(localized: "mucus.sticky", defaultValue: "Sticky", bundle: .module, comment: "Cervical mucus quality")
        case .creamy: String(localized: "mucus.creamy", defaultValue: "Creamy", bundle: .module, comment: "Cervical mucus quality")
        case .watery: String(localized: "mucus.watery", defaultValue: "Watery", bundle: .module, comment: "Cervical mucus quality")
        case .eggWhite: String(localized: "mucus.eggWhite", defaultValue: "Egg white", bundle: .module, comment: "Cervical mucus quality")
        }
    }
}

nonisolated extension Cycle.Ovulation.Evidence {
    public var title: String {
        switch self {
        case .lhTest: String(localized: "Positive LH test", bundle: .module)
        case .temperatureRise(basal: true): String(localized: "Basal body temperature rise", bundle: .module)
        case .temperatureRise(basal: false): String(localized: "Wrist temperature rise", bundle: .module)
        }
    }
}
