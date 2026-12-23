import Foundation

/// What a fresh install's Home focuses on, picked once before goals. Each list leads with the persona's daily
/// question, leaves out what Health Status and its summary card already show and cards that need a scale or blood pressure cuff,
/// and fills every row in both 2 and 3 columns: one device switches between them, so no device check would do.
public nonisolated enum CardPersona: CaseIterable, Identifiable, Sendable {
    case health, recovery, training

    public var id: Self { self }

    /// The cards under the top cards, in order.
    public var cards: [CardID] {
        let kinds: [CardKind] = switch self {
        case .health:
            [.recovery, .heartRate, .activeEnergy, .steps, .sleepStages, .healthAge, .sleepNeed, .lastWorkout,
             .exerciseMinutes, .hrvStatus]
        case .recovery:
            [.recovery, .hrvStatus, .sleepNeed, .recoveryTime, .sleepStages, .heartRate, .sleepConsistency, .lastWorkout,
             .trainingReadiness, .steps]
        case .training:
            [.trainingReadiness, .recoveryTime, .recovery, .exerciseMinutes, .lastWorkout, .weeklyTraining, .vo2Max, .sleepStages,
             .sleepNeed, .hrvStatus]
        }
        return kinds.map { CardID(kind: $0, variant: $0.defaultVariant) }
    }

    /// The top cards, in order (#303): Health Status, the only one that can hint at illness, and the summary card that suits
    /// the persona. The summary cards draw only from heart rate and sleep, so without either they'd stay empty.
    public func topCards(hasSummaryData: Bool) -> TopCards {
        guard hasSummaryData else { return .initial }
        return switch self {
        case .health: TopCards(showing: [.dayProgress, .healthStatus])
        case .recovery: TopCards(showing: [.healthStatus, .overallStatus])
        case .training: TopCards(showing: [.overallStatus, .healthStatus])
        }
    }
}
