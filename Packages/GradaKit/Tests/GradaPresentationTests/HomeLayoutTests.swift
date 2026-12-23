import Foundation
import Testing
@testable import GradaDomain
@testable import GradaPresentation

@MainActor
struct HomeLayoutTests {
    private func kinds(_ rows: [HomeRow<CardID>]) -> [HomeRow<CardKind>] {
        rows.map {
            switch $0 {
            case .cards(let cards): .cards(cards.map(\.kind))
            case .big(let card, let beside): .big(card.kind, beside: beside.map(\.kind))
            }
        }
    }

    @Test func squaresPairUpAndWideCardsFillARow() {
        let rows = HomeLayout.rows(for: [CardKind.sleepStages, .restingHeartRate, .hrv, .steps, .lastWorkout, .activeEnergy])
        #expect(rows == [.cards([.sleepStages]), .cards([.restingHeartRate, .hrv]), .cards([.steps]), .cards([.lastWorkout]), .cards([.activeEnergy])])
    }

    /// A wide card fills a row alone in 2 columns and takes two of 3 beside a square, so no row is left short.
    @Test(arguments: CardPersona.allCases, [2, 3])
    func personaFillsEveryRow(persona: CardPersona, columns: Int) {
        for row in HomeLayout.rows(for: persona.cards, columns: columns) {
            guard case .cards(let cards) = row else {
                Issue.record("\(persona) has a big card, which fills rows differently")
                continue
            }
            let squares = cards.count { $0.size == .square }
            let wides = cards.count - squares
            #expect(squares + 2 * wides == columns, "\(persona) in \(columns) columns: \(cards.map(\.kind))")
        }
    }

    /// Each summary leads with what only its own set has: steps with exercise minutes for Health, sleep consistency for
    /// Recovery, readiness and VO₂ max for Training, so the summaries stay true to the lists (#289).
    @Test func personaSummariesNameWhatSetsThemApart() {
        let distinct: [CardPersona: Set<CardKind>] = [
            .health: [.steps, .exerciseMinutes], .recovery: [.sleepConsistency], .training: [.trainingReadiness, .vo2Max],
        ]
        for (persona, kinds) in distinct {
            #expect(kinds.isSubset(of: persona.cards.map(\.kind)), "\(persona)")
            for other in CardPersona.allCases where other != persona {
                #expect(!kinds.isSubset(of: other.cards.map(\.kind)), "\(other) has \(persona)'s \(kinds)")
            }
        }
        #expect(Set(CardPersona.allCases.map(\.summary)).count == CardPersona.allCases.count)
    }

    /// The summary card on top already shows these (#303).
    @Test(arguments: CardPersona.allCases) func personaDoesNotRepeatItsTopCards(persona: CardPersona) {
        let onTop = Set(persona.topCards(hasSummaryData: true).shown.flatMap(\.cards).map(\.kind))
        #expect(onTop.isDisjoint(with: persona.cards.map(\.kind)))
        #expect(Set(persona.cards).count == persona.cards.count)
    }

    @Test func personaTopCardsPairHealthStatusWithASummary() {
        #expect(CardPersona.health.topCards(hasSummaryData: true).shown == [.dayProgress, .healthStatus])
        #expect(CardPersona.recovery.topCards(hasSummaryData: true).shown == [.healthStatus, .overallStatus])
        #expect(CardPersona.training.topCards(hasSummaryData: true).shown == [.overallStatus, .healthStatus])
        for persona in CardPersona.allCases {
            #expect(persona.topCards(hasSummaryData: false).shown == [.healthStatus], "\(persona)")
        }
    }

    @Test func healthPersonaLayout() {
        #expect(kinds(HomeLayout.rows(for: CardPersona.health.cards)) == [
            .cards([.recovery, .heartRate]), .cards([.activeEnergy, .steps]), .cards([.sleepStages]),
            .cards([.healthAge, .sleepNeed]), .cards([.lastWorkout]), .cards([.exerciseMinutes, .hrvStatus]),
        ])
    }

    @Test func threeColumnsPutAWideCardBesideTheNextSquare() {
        #expect(kinds(HomeLayout.rows(for: CardPersona.health.cards, columns: 3)) == [
            .cards([.recovery, .heartRate, .activeEnergy]), .cards([.steps, .sleepStages]),
            .cards([.healthAge, .sleepNeed, .exerciseMinutes]), .cards([.lastWorkout, .hrvStatus]),
        ])
    }

    @Test func threeColumnsPutASquareBeforeAWideCard() {
        let rows = HomeLayout.rows(for: [CardKind.hrvStatus, .recovery, .steps, .activeEnergy, .lastWorkout, .hrv], columns: 3)
        #expect(rows == [.cards([.hrvStatus, .recovery, .steps]), .cards([.activeEnergy, .lastWorkout]), .cards([.hrv])])
    }

    @Test func threeColumnsFillAShortRowWithALaterSquare() {
        let rows = HomeLayout.rows(for: [CardKind.steps, .hrv, .lastWorkout, .recovery], columns: 3)
        #expect(rows == [.cards([.steps, .hrv, .recovery]), .cards([.lastWorkout])])
    }

    @Test func threeColumnsStackTwoSquaresBesideABigCard() {
        let rows = HomeLayout.rows(for: [CardKind.last30Days, .steps, .hrv, .recovery], columns: 3)
        #expect(rows == [.big(.last30Days, beside: [.steps, .hrv]), .cards([.recovery])])
    }

    @Test func bigCardTakesTheFullWidthWithoutTwoSquares() {
        let rows = HomeLayout.rows(for: [CardKind.last30Days, .steps], columns: 3)
        #expect(rows == [.cards([.last30Days]), .cards([.steps])])
    }
}
