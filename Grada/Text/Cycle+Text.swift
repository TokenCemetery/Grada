import Foundation
import GradaDomain

nonisolated extension FlowDay.Flow {
    var title: String {
        switch self {
        case .unspecified: String(localized: "cycle.period", defaultValue: "Period", comment: "Menstrual period, logged without an amount of flow")
        case .light: String(localized: "Light flow")
        case .medium: String(localized: "Medium flow")
        case .heavy: String(localized: "Heavy flow")
        case .none: String(localized: "No flow")
        }
    }
}

nonisolated extension CycleSign.OvulationTest {
    var title: String {
        switch self {
        case .negative: String(localized: "ovulationTest.negative", defaultValue: "Negative", comment: "Ovulation test result")
        case .luteinizingHormoneSurge: String(localized: "ovulationTest.lhSurge", defaultValue: "LH surge", comment: "Ovulation test result: luteinizing hormone surge, i.e. positive")
        case .indeterminate: String(localized: "ovulationTest.indeterminate", defaultValue: "Indeterminate", comment: "Ovulation test result")
        case .estrogenSurge: String(localized: "ovulationTest.estrogenSurge", defaultValue: "Estrogen surge", comment: "Ovulation test result")
        }
    }
}

nonisolated extension CycleSign.CervicalMucus {
    var title: String {
        switch self {
        case .dry: String(localized: "mucus.dry", defaultValue: "Dry", comment: "Cervical mucus quality")
        case .sticky: String(localized: "mucus.sticky", defaultValue: "Sticky", comment: "Cervical mucus quality")
        case .creamy: String(localized: "mucus.creamy", defaultValue: "Creamy", comment: "Cervical mucus quality")
        case .watery: String(localized: "mucus.watery", defaultValue: "Watery", comment: "Cervical mucus quality")
        case .eggWhite: String(localized: "mucus.eggWhite", defaultValue: "Egg white", comment: "Cervical mucus quality")
        }
    }
}

nonisolated extension Cycle.Ovulation.Evidence {
    var title: String {
        switch self {
        case .lhTest: String(localized: "Positive LH test")
        case .temperatureRise(basal: true): String(localized: "Basal body temperature rise")
        case .temperatureRise(basal: false): String(localized: "Wrist temperature rise")
        }
    }
}
