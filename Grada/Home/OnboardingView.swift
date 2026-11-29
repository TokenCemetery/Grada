import os
import SwiftData
import SwiftUI

/// The first-launch sheet: the Home cards to start with, then the goals. Each step shows only while it's still due;
/// the sheet closes itself once both are saved.
struct OnboardingView: View {
    /// Captured when the sheet opens, so saving the cards pushes the goals instead of swapping the first screen out.
    @State private var choosesCards: Bool
    private let choosesGoals: Bool
    @State private var showsGoals = false

    init(choosesCards: Bool, choosesGoals: Bool) {
        _choosesCards = State(initialValue: choosesCards)
        self.choosesGoals = choosesGoals
    }

    var body: some View {
        NavigationStack {
            if choosesCards {
                CardPersonaView { if choosesGoals { showsGoals = true } }
                    .navigationDestination(isPresented: $showsGoals) {
                        // Going back would add a second set of cards.
                        GoalSetupView().navigationBarBackButtonHidden()
                    }
            } else {
                GoalSetupView()
            }
        }
        .interactiveDismissDisabled()
    }
}

/// Picks the persona whose cards a fresh install starts with.
private struct CardPersonaView: View {
    let onChoose: () -> Void
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.didSeedHomeCards) private var didSeedHomeCards = false

    var body: some View {
        List {
            ForEach(CardPersona.allCases) { persona in
                Section {
                    Button {
                        choose(persona)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(persona.title).font(.headline)
                            Text(persona.summary).font(.subheadline).foregroundStyle(.secondary)
                            Text(persona.cards.map(\.kind.title).joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section {
            } footer: {
                Text("Change your cards any time with Edit on Home.")
            }
        }
        .navigationTitle("Choose your cards")
    }

    private func choose(_ persona: CardPersona) {
        guard !didSeedHomeCards else { return onChoose() }
        for (position, card) in persona.cards.enumerated() {
            modelContext.insert(HomeCard(card, position: position))
        }
        do {
            try modelContext.save()
        } catch {
            // Undone so the screen stays and another tap can try again, instead of marking an empty Home as chosen.
            modelContext.rollback()
            Logger(subsystem: "Grada", category: "Home").error("Saving starting cards failed: \(error.localizedDescription)")
            return
        }
        didSeedHomeCards = true
        onChoose()
    }
}

/// The goals a setup option starts from, before the user reviews them.
private struct GoalChoice: Hashable {
    let goals: [GoalMetric: Double]
    let reason: GoalEntry.Reason
}

/// Shown once in onboarding: picks the starting goals, then reviews them one by one.
private struct GoalSetupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @Environment(HomeModel.self) private var homeModel
    /// The last 7 days per metric; nil until loaded or with less than a week of history.
    @State private var lastWeek: [GoalMetric: [Double?]]?
    @State private var choice: GoalChoice?

    private var store: GoalStore { GoalStore(context: modelContext, source: healthSource) }

    var body: some View {
        List {
            if let lastWeek {
                option(title: String(localized: "From your last 7 days"), summary: String(localized: "Your recent activity"),
                       goals: Goals.fromLastWeek(lastWeek, fallback: .balanced), reason: .lastWeek)
            }
            ForEach(GoalPreset.allCases) { preset in
                option(title: preset.title, summary: preset.summary, goals: preset.goals, reason: .preset)
            }
            Section {
            } footer: {
                Text("Goals adjust every Monday from your progress, and sleep follows your Sleep need. Change them any time in Settings › Goals.")
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Choose your goals")
        // History imports in the background, so check again as data arrives.
        .task(id: homeModel.importer?.revision) { lastWeek = try? await store.lastWeek() }
        .navigationDestination(item: $choice) { choice in
            GoalReviewView(choice: choice, store: store)
        }
    }

    private func option(title: String, summary: String, goals: [GoalMetric: Double], reason: GoalEntry.Reason) -> some View {
        Section {
            Button {
                choice = GoalChoice(goals: goals, reason: reason)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                    Text(GoalMetric.allCases.compactMap { metric in goals[metric].map { "\(metric.title) \(metric.formatted($0))" } }
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The onboarding step after a preset: each goal adjusted on its own, sleep starting at Sleep need or 8 hours. Nothing is saved
/// until Done, because saving goals closes the onboarding sheet.
private struct GoalReviewView: View {
    let choice: GoalChoice
    let store: GoalStore
    @Environment(\.healthSource) private var healthSource
    @State private var goals: [GoalMetric: Double]

    init(choice: GoalChoice, store: GoalStore) {
        self.choice = choice
        self.store = store
        var goals = choice.goals
        goals[.sleep] = SleepNeed.startingGoal
        _goals = State(initialValue: goals)
    }

    var body: some View {
        List {
            Section {
                ForEach(GoalMetric.allCases) { metric in
                    stepper(metric)
                }
            } footer: {
                Text("Goals adjust every Monday from your progress.")
            }
        }
        .navigationTitle("Adjust your goals")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { store.start(with: goals, reason: choice.reason) }
            }
        }
        .task {
            let starting = goals[.sleep]
            let need = (try? await SnapshotBuilder(source: healthSource).personalSleepNeed(fallback: SleepNeed.startingGoal))
                ?? SleepNeed.startingGoal
            // Unless the user already stepped away from the starting goal.
            if goals[.sleep] == starting { goals[.sleep] = GoalMetric.sleep.rounded(need) }
        }
    }

    private func stepper(_ metric: GoalMetric) -> some View {
        let value = Binding { goals[metric] ?? metric.limits.lowerBound } set: { goals[metric] = $0 }
        return Stepper(value: value, in: metric.limits, step: metric.step) {
            LabeledContent(metric.title, value: metric.formatted(value.wrappedValue))
        }
    }
}
