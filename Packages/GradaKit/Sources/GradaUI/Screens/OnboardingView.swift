#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// First-launch setup, shown in place of the tabs so the Apple Health permission sheet can't dismiss it.
public struct OnboardingView: View {
    let welcomes: Bool
    let choosesGoals: Bool
    let choosesCards: Bool
    let startCalibration: () -> Void
    @Environment(\.healthSource) private var source
    @Environment(\.healthImports) private var imports
    @Environment(\.goals) private var goals
    @Environment(\.homeCards) private var home

    public init(welcomes: Bool, choosesGoals: Bool, choosesCards: Bool, startCalibration: @escaping () -> Void) {
        self.welcomes = welcomes
        self.choosesGoals = choosesGoals
        self.choosesCards = choosesCards
        self.startCalibration = startCalibration
    }

    public var body: some View {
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
        .alert(Text("Couldn't save your setup", bundle: .module), isPresented: $model.saveFailed) {
            Button(String(localized: "OK", bundle: .module), role: .cancel) {}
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
    let title: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title.frame(maxWidth: .infinity)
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
                Image("AppLogo", bundle: .main)
                    .resizable()
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                Text("Welcome to Grada", bundle: .module).font(.largeTitle.bold())
                Text("Grada turns your Apple Health data into a daily picture of your sleep, recovery and activity, with goals that adjust every week.", bundle: .module)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .padding(.top, 40)
        }
        .safeAreaInset(edge: .bottom) {
            StepButton(title: Text("Continue", bundle: .module), action: next)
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
                row(Text("Activity and workouts", bundle: .module), Text("Sets your activity goals and training load.", bundle: .module), icon: "figure.run", color: .green)
                row(Text("Sleep", bundle: .module), Text("Works out your sleep score and how much sleep you need.", bundle: .module), icon: "bed.double.fill", color: .indigo)
                row(Text("Heart and vitals", bundle: .module), Text("Shows your recovery, stress and changes from your usual range.", bundle: .module), icon: "heart.fill", color: .red)
                row(Text("Body measurements", bundle: .module), Text("Tracks your weight, body composition and blood pressure.", bundle: .module), icon: "figure", color: .purple)
                row(Text("Age and sex", bundle: .module), Text("Fits heart rate zones, sleep need and Health age to you.", bundle: .module), icon: "person.fill", color: .blue)
                row(Text("Cycle, daylight, alcohol and caffeine", bundle: .module), Text("Adds your cycle to the calendar and suggests journal tags.", bundle: .module),
                    icon: "calendar", color: .orange)
            } header: {
                Text("Grada reads Apple Health to calculate your scores and set your starting goals.", bundle: .module)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textCase(nil)
                    .padding(.bottom, 8)
            } footer: {
                Text("Grada only reads this data and never changes it. Your health data stays on this device.", bundle: .module)
            }
        }
        .navigationTitle(Text("Apple Health access", bundle: .module))
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if model.isCheckingAccess {
                    ProgressView { Text("Checking for health data…", bundle: .module) }.padding()
                } else if let check = model.accessCheck, !check.canRead {
                    Button(String(localized: "Continue Without Data", bundle: .module)) { model.continueWithoutData() }
                        .padding(.top, 8)
                    StepButton(title: Text("Retry", bundle: .module), action: checkAccess)
                } else {
                    StepButton(title: Text("Continue", bundle: .module), action: checkAccess)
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
                Label(String(localized: "Grada can read your Apple Health data.", bundle: .module), systemImage: "checkmark.circle.fill")
            } else if !check.failures.isEmpty {
                Text("Grada couldn’t ask for Apple Health access. Try again, or continue without it.", bundle: .module)
            } else {
                Text("Apple Health returned no data. Allow Grada to read it in Health › Sharing › Apps › Grada, then try again.", bundle: .module)
                Button(String(localized: "Open Health App", bundle: .module)) {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                }
            }
        }
    }

    private func row(_ title: Text, _ reason: Text, icon: String, color: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                title
                reason.font(.subheadline).foregroundStyle(.secondary)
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
        .navigationTitle(Text("Calibration", bundle: .module))
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            if model.outcome != nil {
                VStack(spacing: 0) {
                    if model.canRetryCalibration {
                        Button(String(localized: "Retry", bundle: .module)) { model.retryCalibration() }
                            .padding(.top, 8)
                    }
                    StepButton(title: Text("Continue", bundle: .module), action: finish)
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
                    Text("Calibrating Grada", bundle: .module).font(.title2.bold())
                    Text("Grada is learning your routine from your health history to set your starting goals. This can take several minutes.", bundle: .module)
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
            ProgressView(value: progress) { Text("Importing your \(source) history", bundle: .module) }
        } else {
            ProgressView { Text("Checking for health data…", bundle: .module) }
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
                            Text(goal.isLearning ? metric.learningText(goal.observationCount) : String(localized: "Personalized", bundle: .module))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calibration-\(metric.rawValue)")
                }
            } footer: {
                if GoalMetric.allCases.contains(where: { model.goals[$0]?.isLearning != false }) {
                    Text("We’ll personalize the remaining goals as more data comes in.", bundle: .module)
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ outcome: OnboardingViewModel.Outcome) -> some View {
        switch outcome {
        case .importStopped(let failedSources):
            let sources = failedSources.formatted(.list(type: .and))
            Text("Import stopped for \(sources). You can retry or continue with the data available.", bundle: .module)
        case .goalsNotRead:
            Text("Grada couldn’t check your goals. You can retry or continue with the goals shown.", bundle: .module)
        case .noData:
            Text("No health data was available. You can start with these goals while Grada learns your routine.", bundle: .module)
        case .ready:
            Text("Your starting goals", bundle: .module)
                .font(.headline)
        }
    }

    private func target(_ goal: GoalCalibration) -> String {
        let amount = goal.metric.formatted(goal.value)
        if goal.metric.isWeekly { return amount }
        if goal.metric == .sleep { return String(localized: "\(amount) a night", bundle: .module) }
        return String(localized: "\(amount) a day", bundle: .module)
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
                Text("Tap Customize on Home tab to change your cards any time", bundle: .module)
            }
        }
        .listSectionSpacing(.compact)
        .task { await model.checkSummaryData() }
        .navigationTitle(Text("Choose your cards", bundle: .module))
        .navigationBarTitleDisplayMode(.large)
    }
}
#endif
