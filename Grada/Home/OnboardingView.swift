import GradaData
import GradaDomain
import SwiftUI

/// First-launch setup, shown in place of the tabs so the Apple Health permission sheet can't dismiss it.
struct OnboardingView: View {
    let welcomes: Bool
    let choosesGoals: Bool
    let choosesCards: Bool
    let startCalibration: () -> Void
    @Environment(\.healthSource) private var source
    @Environment(\.healthImports) private var imports
    @Environment(GoalStore.self) private var goals
    @Environment(HomeStore.self) private var home

    var body: some View {
        OnboardingContent(model: OnboardingViewModel(first: choosesGoals ? (welcomes ? .welcome : .calibration) : .cards,
                                                     source: source, goals: goals, home: home, imports: imports,
                                                     startCalibration: startCalibration),
                          choosesCards: choosesCards)
    }
}

/// Its own view, since a view can't build its model from its own environment.
private struct OnboardingContent: View {
    @State private var model: OnboardingViewModel
    /// Not the model's: cards that iCloud brings during setup change it.
    let choosesCards: Bool
    @AppStorage(SettingsKey.didSeedHomeCards) private var didSeedHomeCards = false
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial

    init(model: OnboardingViewModel, choosesCards: Bool) {
        _model = State(initialValue: model)
        self.choosesCards = choosesCards
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            step(model.first)
                .navigationDestination(for: OnboardingViewModel.Step.self, destination: step)
        }
        .alert("Couldn't save your setup", isPresented: $model.saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func step(_ step: OnboardingViewModel.Step) -> some View {
        switch step {
        case .welcome:
            WelcomeStep { model.finishWelcome() }
        case .healthAccess:
            HealthAccessStep(model: model)
        case .calibration:
            CalibrationStep(model: model) { model.acceptGoals(choosesCards: choosesCards) }
        case .cards:
            CardPersonaStep(model: model) { persona in
                guard !didSeedHomeCards, let saved = model.saveCards(persona) else { return }
                if case .seeded(let startingTopCards) = saved { topCards = startingTopCards }
                didSeedHomeCards = true
            }
        }
    }
}

private struct StepButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding()
    }
}

private struct WelcomeStep: View {
    let next: () -> Void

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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .padding(.top, 40)
        }
        .safeAreaInset(edge: .bottom) {
            StepButton(title: "Continue", action: next)
        }
    }
}

/// Says what Grada reads and why, brings up the Apple Health sheet, then checks that something is readable (#295).
private struct HealthAccessStep: View {
    let model: OnboardingViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let check = model.accessCheck, !model.isCheckingAccess { status(check) }
            Section {
                row("Activity and workouts", "Sets your activity goals and training load.", icon: "figure.run", color: .green)
                row("Sleep", "Works out your sleep score and how much sleep you need.", icon: "bed.double.fill", color: .indigo)
                row("Heart and vitals", "Shows your recovery, stress and changes from your usual range.", icon: "heart.fill", color: .red)
                row("Body measurements", "Tracks your weight, body composition and blood pressure.", icon: "figure", color: .purple)
                row("Age and sex", "Fits heart rate zones, sleep need and Health age to you.", icon: "person.fill", color: .blue)
                row("Cycle, daylight, alcohol and caffeine", "Adds your cycle to the calendar and suggests journal tags.",
                    icon: "calendar", color: .orange)
            } header: {
                Text("Grada reads Apple Health to calculate your scores and set your starting goals.")
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textCase(nil)
                    .padding(.bottom, 8)
            } footer: {
                Text("Grada only reads this data and never changes it. Your health data stays on this device.")
            }
        }
        .navigationTitle("Apple Health access")
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if model.isCheckingAccess {
                    ProgressView { Text("Checking for health data…") }.padding()
                } else if let check = model.accessCheck, !check.canRead {
                    Button("Continue Without Data") { model.continueWithoutData() }
                        .padding(.top, 8)
                    StepButton(title: "Retry", action: checkAccess)
                } else {
                    StepButton(title: "Continue", action: checkAccess)
                }
            }
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private func checkAccess() {
        Task { await model.checkAccess() }
    }

    @ViewBuilder
    private func status(_ check: HealthAccessCheck) -> some View {
        Section {
            if check.canRead {
                Label("Grada can read your Apple Health data.", systemImage: "checkmark.circle.fill")
            } else if !check.failures.isEmpty {
                Text("Grada couldn’t ask for Apple Health access. Try again, or continue without it.")
            } else {
                Text("Apple Health returned no data. Allow Grada to read it in Health › Sharing › Apps › Grada, then try again.")
                Button("Open Health App") {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ reason: LocalizedStringKey, icon: String, color: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(reason).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CalibrationStep: View {
    let model: OnboardingViewModel
    let finish: () -> Void

    var body: some View {
        Group {
            if let outcome = model.outcome { goalList(outcome) } else { progress }
        }
        .animation(.default, value: model.outcome == nil)
        .navigationTitle("Calibration")
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            if model.outcome != nil {
                VStack(spacing: 0) {
                    if model.canRetryCalibration {
                        Button("Retry") { model.retryCalibration() }
                            .padding(.top, 8)
                    }
                    StepButton(title: "Continue", action: finish)
                }
                .background(.bar)
            }
        }
        .task(id: model.attempt) { await model.calibrate() }
    }

    /// Goals can still change while data arrives, so none show until the import ends (#296).
    private var progress: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "heart.text.square")
                        .font(.system(size: 64))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("Calibrating Grada").font(.title2.bold())
                    Text("Grada is learning your routine from your health history to set your starting goals. This can take several minutes.")
                        .foregroundStyle(.secondary)
                    importProgress.padding(.top, 8)
                }
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    @ViewBuilder
    private var importProgress: some View {
        if let (source, progress) = model.historyImport {
            ProgressView(value: progress) { Text("Importing your \(source) history") }
        } else {
            ProgressView { Text("Checking for health data…") }
        }
    }

    private func goalList(_ outcome: OnboardingViewModel.Outcome) -> some View {
        List {
            Section {
                summary(outcome)
            }
            Section {
                ForEach(GoalMetric.allCases) { metric in
                    let goal = model.goals[metric] ?? GoalCalibration.starting(metric)
                    LabeledContent {
                        Text(target(goal)).monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(metric.title)
                            Text(goal.isLearning ? metric.learningText(goal.observationCount) : String(localized: "Personalized"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calibration-\(metric.rawValue)")
                }
            } footer: {
                if GoalMetric.allCases.contains(where: { model.goals[$0]?.isLearning != false }) {
                    Text("We’ll personalize the remaining goals as more data comes in.")
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ outcome: OnboardingViewModel.Outcome) -> some View {
        switch outcome {
        case .importStopped(let failedSources):
            let sources = failedSources.formatted(.list(type: .and))
            Text("Import stopped for \(sources). You can retry or continue with the data available.")
        case .goalsNotRead:
            Text("Grada couldn’t check your goals. You can retry or continue with the goals shown.")
        case .noData:
            Text("No health data was available. You can start with these goals while Grada learns your routine.")
        case .ready:
            Text("Your starting goals")
                .font(.headline)
        }
    }

    private func target(_ goal: GoalCalibration) -> String {
        let amount = goal.metric.formatted(goal.value)
        if goal.metric.isWeekly { return amount }
        if goal.metric == .sleep { return String(localized: "\(amount) a night") }
        return String(localized: "\(amount) a day")
    }
}
/// Picks the persona whose cards a fresh install starts with.
private struct CardPersonaStep: View {
    let model: OnboardingViewModel
    let choose: (CardPersona) -> Void

    var body: some View {
        List {
            ForEach(CardPersona.allCases) { persona in
                let topCards = model.topCards(for: persona)
                Section {
                    Button {
                        choose(persona)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(persona.title).font(.headline)
                                Text(persona.summary).font(.subheadline).foregroundStyle(.secondary)
                                Text((topCards.shown.map(\.title) + persona.cards.map(\.kind.title)).joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section {
            } footer: {
                Text("Tap Customize on Home tab to change your cards any time")
            }
        }
        .listSectionSpacing(.compact)
        .task { await model.checkSummaryData() }
        .navigationTitle("Choose your cards")
        .navigationBarTitleDisplayMode(.large)
    }
}
