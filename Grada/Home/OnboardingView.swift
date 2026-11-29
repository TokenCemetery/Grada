import os
import SwiftData
import SwiftUI

/// First-launch setup, shown in place of the tabs. A fresh install goes Welcome (which asks for Apple Health), Profile,
/// Cards, goal presets, then one screen per goal; otherwise only the steps still due. Every step can go back,
/// and nothing is saved until Done, so setup, which gives way to the tabs once cards and goals exist, stays until then.
struct OnboardingView: View {
    /// Captured when setup opens, so saving doesn't swap the first screen out.
    @State private var welcomes: Bool
    @State private var choosesGoals: Bool
    /// Asks for Apple Health and starts the import.
    let askForHealth: () async -> Void
    @State private var path: [OnboardingStep] = []
    @State private var setup = OnboardingSetup()
    @State private var saveFailed = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @AppStorage(SettingsKey.didSeedHomeCards) private var didSeedHomeCards = false

    /// `welcomes` is a fresh install: Welcome, Profile and Cards come first.
    init(welcomes: Bool, choosesGoals: Bool, askForHealth: @escaping () async -> Void) {
        _welcomes = State(initialValue: welcomes)
        _choosesGoals = State(initialValue: choosesGoals)
        self.askForHealth = askForHealth
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if welcomes {
                    WelcomeStep {
                        await askForHealth()
                        push(.profile)
                    }
                } else {
                    GoalPresetStep(setup: $setup, choose: choose)
                }
            }
            .navigationDestination(for: OnboardingStep.self) { step in
                switch step {
                case .profile:
                    ProfileStep(setup: $setup) { push(.cards) }
                case .cards:
                    CardPersonaStep(selected: setup.persona) { persona in
                        setup.persona = persona
                        if choosesGoals { push(.presets) } else { finish() }
                    }
                case .presets:
                    GoalPresetStep(setup: $setup, choose: choose)
                case .goal(let metric):
                    goalStep(metric)
                }
            }
        }
        .alert("Couldn't save your setup", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tap Done to try again.")
        }
    }

    /// A second tap while the first push is still animating doesn't push the step again.
    private func push(_ step: OnboardingStep) {
        guard path.last != step else { return }
        path.append(step)
    }

    /// Starts every goal from the chosen option; going back and choosing again starts over.
    private func choose(_ goals: [GoalMetric: Double], reason: GoalEntry.Reason, preset: GoalPreset) {
        setup.goals = goals
        setup.goals[.sleep] = SleepNeed.startingGoal
        setup.reason = reason
        setup.preset = preset
        push(.goal(GoalMetric.allCases[0]))
    }

    private func goalStep(_ metric: GoalMetric) -> some View {
        let index = GoalMetric.allCases.firstIndex(of: metric)!
        let next = GoalMetric.allCases.dropFirst(index + 1).first
        let value = Binding { setup.goals[metric] ?? metric.limits.lowerBound } set: { setup.goals[metric] = $0 }
        return GoalStep(metric: metric, value: value, subtitle: setup.subtitle(metric), isLast: next == nil) {
            if let next { push(.goal(next)) } else { finish() }
        }
    }

    /// Saves the whole setup at once. The cards go first: if they fail, nothing is saved, and Done can be tapped again.
    private func finish() {
        // Cards that iCloud brought meanwhile count as chosen.
        if let persona = setup.persona, !didSeedHomeCards {
            for (position, card) in persona.cards.enumerated() {
                modelContext.insert(HomeCard(card, position: position))
            }
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                Logger(subsystem: "Grada", category: "Home").error("Saving starting cards failed: \(error.localizedDescription)")
                saveFailed = true
                return
            }
            didSeedHomeCards = true
        }
        let defaults = UserDefaults.standard
        let name = setup.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { defaults.set(name, forKey: EnteredProfile.nameKey) }
        if let birthDate = setup.birthDate { defaults.set(birthDate.timeIntervalSince1970, forKey: EnteredProfile.birthDateKey) }
        if !setup.sex.isEmpty { defaults.set(setup.sex, forKey: EnteredProfile.sexKey) }
        // Goals that iCloud brought meanwhile aren't doubled.
        if choosesGoals, (try? modelContext.fetchCount(FetchDescriptor<GoalChange>())) == 0 {
            GoalStore(context: modelContext, source: healthSource).start(with: setup.goals, reason: setup.reason)
        }
    }
}

private enum OnboardingStep: Hashable {
    case profile, cards, presets
    case goal(GoalMetric)
}

/// Everything chosen so far, kept until Done.
private struct OnboardingSetup {
    var name = ""
    /// Nil until picked, so a placeholder date isn't saved as theirs.
    var birthDate: Date?
    /// A `BiologicalSex` raw value; empty when not picked.
    var sex = ""
    var persona: CardPersona?
    var goals: [GoalMetric: Double] = [:]
    var reason = GoalEntry.Reason.preset
    /// What goals without a week of data started from; Balanced for "From your last 7 days".
    var preset = GoalPreset.balanced
    /// The last 7 days per metric; nil until loaded or with less than a week of history.
    var lastWeek: [GoalMetric: [Double?]]?
    /// The learned Sleep need; nil until loaded or without enough weekend nights.
    var sleepNeed: TimeInterval?

    /// "Your last 7 days: 9 750 a day" with a week of data, otherwise the preset's value.
    func subtitle(_ metric: GoalMetric) -> String {
        if metric == .sleep {
            return sleepNeed.map { String(localized: "Your Sleep need: \(SnapshotBuilder.hoursMinutes($0))") }
                ?? String(localized: "Recommended: \(SnapshotBuilder.hoursMinutes(SleepNeed.startingGoal))",
                          comment: "The sleep goal offered before Sleep need is learned")
        }
        if let lastWeek, lastWeek[metric]?.contains(where: { $0 != nil }) == true,
           let value = Goals.fromLastWeek(lastWeek, fallback: preset)[metric] {
            return String(localized: "Your last 7 days: \(amount(metric, value))")
        }
        return String(localized: "\(preset.title) preset: \(amount(metric, preset.goals[metric] ?? 0))",
                      comment: "The preset a goal started from and its value, e.g. Balanced preset: 7 500 a day")
    }

    private func amount(_ metric: GoalMetric, _ value: Double) -> String {
        metric.isWeekly ? metric.formatted(value)
            : String(localized: "\(metric.formatted(value)) a day", comment: "A daily goal amount, e.g. 7 500 a day")
    }
}

/// The full-width button each step ends with.
private struct StepButton: View {
    let title: LocalizedStringKey
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy { ProgressView() } else { Text(title) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isBusy)
        .padding()
    }
}

/// What Grada does, before Apple Health asks for access. Profile waits for the answer, so it doesn't show behind the
/// permission sheet.
private struct WelcomeStep: View {
    let next: () async -> Void
    @State private var isAsking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image("AppLogo")
                    .resizable()
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                Text("Welcome to Grada").font(.largeTitle.bold())
                Text("Grada turns your Apple Health data into a daily picture of your sleep, recovery and activity, with goals that adjust every week.")
                Text("Next, Grada asks to read Apple Health. Your health data stays on this device.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .padding(.top, 40)
        }
        .safeAreaInset(edge: .bottom) {
            StepButton(title: "Continue", isBusy: isAsking) {
                isAsking = true
                Task {
                    await next()
                    isAsking = false
                }
            }
        }
    }
}

/// Name, and the age and sex Apple Health doesn't provide; all optional.
private struct ProfileStep: View {
    @Binding var setup: OnboardingSetup
    let next: () -> Void
    @Environment(HomeModel.self) private var model
    /// Which values Apple Health provides; nil until checked.
    @State private var provided: (age: Bool, sex: Bool)?

    var body: some View {
        Form {
            Section {
                TextField("Your Name", text: $setup.name)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            } footer: {
                Text("Notifications greet you by it. Kept on this device.")
            }
            if let provided, !provided.age || !provided.sex {
                Section {
                    // Unset until added, so a placeholder date can't look saved.
                    if !provided.age, let birthDate = setup.birthDate {
                        DatePicker("Birth Date", selection: Binding { birthDate } set: { setup.birthDate = $0 },
                                   in: ...Date.now, displayedComponents: .date)
                    } else if !provided.age {
                        Button("Add Birth Date") {
                            setup.birthDate = Calendar.current.date(byAdding: .year, value: -30, to: .now)!
                        }
                    }
                    if !provided.sex {
                        Picker("Sex", selection: $setup.sex) {
                            Text("Not Set").tag("")
                            Text("Female").tag(BiologicalSex.female.rawValue)
                            Text("Male").tag(BiologicalSex.male.rawValue)
                        }
                    }
                } header: {
                    Text("Not in Apple Health")
                } footer: {
                    Text("Used for Resources, Health age and Sleep need. Change them any time in Settings › Profile.")
                }
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.large)
        .task { provided = model.sourcesProvideProfile() }
        .safeAreaInset(edge: .bottom) { StepButton(title: "Next", action: next) }
    }
}

/// Picks the persona whose cards a fresh install starts with.
private struct CardPersonaStep: View {
    let selected: CardPersona?
    let choose: (CardPersona) -> Void

    var body: some View {
        List {
            ForEach(CardPersona.allCases) { persona in
                Section {
                    Button {
                        choose(persona)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(persona.title).font(.headline)
                                Text(persona.summary).font(.subheadline).foregroundStyle(.secondary)
                                Text(persona.cards.map(\.kind.title).joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if persona == selected {
                                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                            }
                        }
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
        .listSectionSpacing(.compact)
        .navigationTitle("Choose your cards")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// Picks the level every goal starts from, before each is set on its own screen.
private struct GoalPresetStep: View {
    @Binding var setup: OnboardingSetup
    let choose: (_ goals: [GoalMetric: Double], _ reason: GoalEntry.Reason, _ preset: GoalPreset) -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @Environment(HomeModel.self) private var homeModel

    var body: some View {
        List {
            if let lastWeek = setup.lastWeek {
                option(title: String(localized: "From your last 7 days"), summary: String(localized: "Your recent activity"),
                       goals: Goals.fromLastWeek(lastWeek, fallback: .balanced), reason: .lastWeek, preset: .balanced)
            }
            ForEach(GoalPreset.allCases) { preset in
                option(title: preset.title, summary: preset.summary, goals: preset.goals, reason: .preset, preset: preset)
            }
            Section {
            } footer: {
                Text("Goals adjust every Monday from your progress, and sleep follows your Sleep need. Change them any time in Settings › Goals.")
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Choose your goals")
        .navigationBarTitleDisplayMode(.large)
        // History imports in the background, so check again as data arrives.
        .task(id: homeModel.importer?.revision) {
            setup.lastWeek = try? await GoalStore(context: modelContext, source: healthSource).lastWeek()
            // 0 means too few weekend nights to learn from.
            let need = (try? await SnapshotBuilder(source: healthSource).personalSleepNeed(fallback: 0)) ?? 0
            setup.sleepNeed = need > 0 ? need : nil
        }
    }

    private func option(title: String, summary: String, goals: [GoalMetric: Double], reason: GoalEntry.Reason,
                        preset: GoalPreset) -> some View {
        Section {
            Button {
                choose(goals, reason, preset)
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

/// One goal: where it starts from, its value, and Next (Done on the last).
private struct GoalStep: View {
    let metric: GoalMetric
    @Binding var value: Double
    let subtitle: String
    let isLast: Bool
    let next: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Text(subtitle)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            Text(metric.formatted(value))
                .font(.system(size: 56, weight: .bold))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Stepper(metric.title, value: $value, in: metric.limits, step: metric.step)
                .labelsHidden()
            Spacer()
            Spacer()
        }
        .padding()
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) { StepButton(title: isLast ? "Done" : "Next", action: next) }
    }
}
