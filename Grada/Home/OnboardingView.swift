import os
import SwiftData
import SwiftUI

/// First-launch setup, shown in place of the tabs so the Apple Health permission sheet can't dismiss it.
struct OnboardingView: View {
    @State private var first: OnboardingStep
    @State private var path: [OnboardingStep] = []
    @State private var saveFailed = false
    @State private var authorizationFailures: Set<String>?
    @Environment(HomeModel.self) private var homeModel
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @AppStorage(SettingsKey.didSeedHomeCards) private var didSeedHomeCards = false
    @AppStorage(SettingsKey.topCards) private var topCards = TopCards.initial
    let choosesCards: Bool
    let startCalibration: () -> Void

    init(welcomes: Bool, choosesGoals: Bool, choosesCards: Bool, startCalibration: @escaping () -> Void) {
        _first = State(initialValue: choosesGoals ? (welcomes ? .welcome : .calibration) : .cards)
        self.choosesCards = choosesCards
        self.startCalibration = startCalibration
    }

    var body: some View {
        NavigationStack(path: $path) {
            step(first)
                .navigationDestination(for: OnboardingStep.self, destination: step)
        }
        .alert("Couldn't save your setup", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func step(_ step: OnboardingStep) -> some View {
        switch step {
        case .welcome:
            WelcomeStep { push(.healthAccess) }
        case .healthAccess:
            HealthAccessStep { failures in
                authorizationFailures = failures
                startCalibration()
                push(.calibration)
            }
        case .calibration:
            CalibrationStep(authorizationFailures: authorizationFailures) { goals in
                do {
                    try GoalStore(context: modelContext, source: healthSource).finishCalibration(goals)
                    if choosesCards { push(.cards) }
                    Task { await homeModel.importer?.startBackgroundUpdates() }
                } catch {
                    Logger(subsystem: "Grada", category: "Goals").error("Saving starting goals failed: \(error.localizedDescription)")
                    saveFailed = true
                }
            }
        case .cards:
            CardPersonaStep { persona, startingTopCards in
                // Cards restored while setup was running count as chosen.
                guard !didSeedHomeCards else { return }
                do {
                    if try modelContext.fetchCount(FetchDescriptor<HomeCard>()) == 0 {
                        try HomeStore(context: modelContext).seed(persona)
                        topCards = startingTopCards
                    }
                    didSeedHomeCards = true
                } catch {
                    Logger(subsystem: "Grada", category: "Home").error("Saving starting cards failed: \(error.localizedDescription)")
                    saveFailed = true
                }
            }
        }
    }

    /// A second tap while the first push is still animating doesn't push the step again.
    private func push(_ step: OnboardingStep) {
        guard path.last != step else { return }
        path.append(step)
    }
}

private enum OnboardingStep: Hashable {
    case welcome, healthAccess, calibration, cards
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
    /// Takes the names of the sources whose permission request failed.
    let next: (Set<String>) -> Void
    @Environment(HomeModel.self) private var homeModel
    @Environment(\.openURL) private var openURL
    @State private var check: HealthAccessCheck?
    @State private var isChecking = false

    var body: some View {
        List {
            if let check, !isChecking { status(check) }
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
                if isChecking {
                    ProgressView { Text("Checking for health data…") }.padding()
                } else if let check, !check.canRead {
                    Button("Continue Without Data") { next(check.failures) }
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
        guard !isChecking else { return }
        isChecking = true
        Task {
            // Sample data has no importer and nothing to ask for.
            let result = await homeModel.importer?.checkHealthAccess() ?? HealthAccessCheck(canRead: true)
            check = result
            isChecking = false
            if result.canRead { next(result.failures) }
        }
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
    let authorizationFailures: Set<String>?
    let finish: ([GoalMetric: GoalCalibration]) -> Void
    @Environment(HomeModel.self) private var homeModel
    @Environment(\.modelContext) private var modelContext
    @Environment(\.healthSource) private var healthSource
    @State private var goals: [GoalMetric: GoalCalibration] = [:]
    @State private var result: CalibrationImportResult?
    @State private var readFailed = false
    @State private var attempt = 0

    private var importer: HealthImporter? { homeModel.importer }
    private var store: GoalStore { GoalStore(context: modelContext, source: healthSource) }

    var body: some View {
        Group {
            if let result { goalList(result) } else { progress }
        }
        .animation(.default, value: result == nil)
        .navigationTitle("Calibration")
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom) {
            if result != nil {
                VStack(spacing: 0) {
                    if readFailed || result?.failedSources.isEmpty == false {
                        Button("Retry") {
                            result = nil
                            readFailed = false
                            attempt += 1
                        }
                        .padding(.top, 8)
                    }
                    StepButton(title: "Continue") { finish(goals) }
                }
                .background(.bar)
            }
        }
        .task(id: attempt) {
            guard result == nil else { return }
            let imported = await importer?.importForCalibration(afterAuthorization: attempt == 0 ? authorizationFailures : nil)
                ?? CalibrationImportResult(foundData: true)
            guard !Task.isCancelled else { return }
#if DEBUG
            // Sample data has nothing to import, so UI tests ask for time to see this state.
            if ProcessInfo.processInfo.arguments.contains("-SlowCalibration") { try? await Task.sleep(for: .seconds(5)) }
#endif
            await readGoals()
            guard !Task.isCancelled else { return }
            result = imported
        }
    }

    private func readGoals() async {
        do {
            let calibrated = try await store.calibration()
            if !Task.isCancelled { goals = calibrated }
        } catch {
            guard !Task.isCancelled else { return }
            if let error = error as? GoalCalibrationReadError {
                goals.merge(error.partial) { _, available in available }
            }
            readFailed = true
        }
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
        if let importer, importer.hasHistoryTotal, let progress = importer.historyProgress, progress < 1,
           let source = importer.historySource {
            ProgressView(value: progress) { Text("Importing your \(source) history") }
        } else {
            ProgressView { Text("Checking for health data…") }
        }
    }

    private func goalList(_ result: CalibrationImportResult) -> some View {
        List {
            Section {
                outcome(result)
            }
            Section {
                ForEach(GoalMetric.allCases) { metric in
                    let goal = goals[metric] ?? GoalCalibration.starting(metric)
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
                if GoalMetric.allCases.contains(where: { goals[$0]?.isLearning != false }) {
                    Text("We’ll personalize the remaining goals as more data comes in.")
                }
            }
        }
    }

    @ViewBuilder
    private func outcome(_ result: CalibrationImportResult) -> some View {
        if !result.failedSources.isEmpty {
            let sources = result.failedSources.sorted().formatted(.list(type: .and))
            Text("Import stopped for \(sources). You can retry or continue with the data available.")
        } else if readFailed {
            Text("Grada couldn’t check your goals. You can retry or continue with the goals shown.")
        } else if !result.foundData, goals.values.allSatisfy({ $0.observationCount == 0 }) {
            Text("No health data was available. You can start with these goals while Grada learns your routine.")
        } else {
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
    let choose: (CardPersona, TopCards) -> Void
    @Environment(\.healthSource) private var healthSource
    /// True until checked, as most people reach this step with a watch's data.
    @State private var hasSummaryData = true

    var body: some View {
        List {
            ForEach(CardPersona.allCases) { persona in
                let topCards = persona.topCards(hasSummaryData: hasSummaryData)
                Section {
                    Button {
                        choose(persona, topCards)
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
        .task { hasSummaryData = await TopCards.hasSummaryData(healthSource) }
        .navigationTitle("Choose your cards")
        .navigationBarTitleDisplayMode(.large)
    }
}
