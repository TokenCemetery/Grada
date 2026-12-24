#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// Settings › Goals: each goal, its latest change, edit, and re-pick a preset.
struct GoalsView: View {
    @Environment(\.healthSource) private var healthSource
    @Environment(\.goals) private var goals
    @State private var sleepNeed = SleepNeed.baseline
    @State private var editing: GoalMetric?
    @State private var saveFailed = false
    @State private var pendingPreset: GoalPreset?

    private var history: GoalHistory { goals.history }
    private var today: Date { Calendar.current.startOfDay(for: .now) }

    var body: some View {
        List {
            Section {
                ForEach(GoalMetric.allCases) { metric in
                    Button { editing = metric } label: { row(metric) }
                        .buttonStyle(.plain)
                }
            } footer: {
                Text("Grada can ease activity goals after a difficult week. Two strong weeks can lead to a small increase when you’re ready.", bundle: .module)
            }
            Section {
                Menu(String(localized: "Reset to a Preset", bundle: .module)) {
                    ForEach(GoalPreset.allCases) { preset in
                        Button(String(localized: "\(preset.title): \(preset.summary)", bundle: .module)) { pendingPreset = preset }
                    }
                }
            } footer: {
                Text("Changes activity goals starting today. Sleep stays the same.", bundle: .module)
            }
        }
        .navigationTitle(Text("Goals", bundle: .module))
        .task {
            if let need = try? await DailyScores(source: healthSource, now: .now, goals: GoalHistory()).personalSleepNeed() {
                sleepNeed = need
            }
        }
        .sheet(item: $editing) { metric in
            GoalEditor(metric: metric, current: history.value(metric, on: today) ?? defaultValue(metric)) { value in
                try goals.edit(metric, to: value)
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(Text("Reset activity goals to \(pendingPreset?.title ?? "")?", bundle: .module), isPresented: Binding(
            get: { pendingPreset != nil }, set: { if !$0 { pendingPreset = nil } }
        ), titleVisibility: .visible) {
            Button(String(localized: "Reset Goals", bundle: .module)) {
                if let pendingPreset {
                    do {
                        try goals.start(with: pendingPreset.goals, reason: .preset)
                    } catch {
                        saveFailed = true
                    }
                }
            }
        }
        .alert(Text("Couldn’t save goals", bundle: .module), isPresented: $saveFailed) {
            Button(String(localized: "OK", bundle: .module), role: .cancel) {}
        }
    }

    private func row(_ metric: GoalMetric) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(metric.title)
                Text(changeText(metric)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(metric.formatted(history.value(metric, on: today) ?? defaultValue(metric)))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func changeText(_ metric: GoalMetric) -> String {
        if let progress = history.learningProgress(metric, on: today) {
            return metric.learningText(progress.observationCount)
        }
        if let week = history.latestStrongWeek(metric), Calendar.current.isDate(week, equalTo: today, toGranularity: .weekOfYear) {
            return String(localized: "A strong week. Let’s keep this pace.", bundle: .module)
        }
        if metric == .sleep, history.value(.sleep, on: today) == nil { return String(localized: "Follows your Sleep need", bundle: .module) }
        guard let (entry, previous) = history.latestChange(metric) else { return String(localized: "Not set", bundle: .module) }
        let date = entry.effectiveFrom.formatted(.dateTime.day().month(.abbreviated))
        switch entry.reason {
        case .learning: return metric.learningText(0)
        case .calibrated: return String(localized: "Personalized", bundle: .module)
        case .preset: return String(localized: "Set from a preset on \(date)", bundle: .module)
        case .lastWeek: return String(localized: "Set from your last 7 days on \(date)", bundle: .module)
        case .edit: return String(localized: "Changed by you on \(date)", bundle: .module)
        case .automatic:
            guard let previous else { return String(localized: "Adjusted on \(date)", bundle: .module) }
            let from = metric.formatted(previous)
            let to = metric.formatted(entry.value)
            return entry.value > previous
                ? String(localized: "Two strong weeks. Let’s try a little more. \(from) → \(to) · \(date)", bundle: .module)
                : String(localized: "Let’s take it a little easier. \(from) → \(to) · \(date)", bundle: .module)
        }
    }

    private func defaultValue(_ metric: GoalMetric) -> Double {
        GoalPreset.balanced.goals[metric] ?? sleepNeed
    }
}

private struct GoalEditor: View {
    let metric: GoalMetric
    @State var value: Double
    @State private var saveFailed = false
    let save: (Double) throws -> Void
    @Environment(\.dismiss) private var dismiss

    init(metric: GoalMetric, current: Double, save: @escaping (Double) throws -> Void) {
        self.metric = metric
        _value = State(initialValue: current)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(metric.formatted(value)).font(.largeTitle.weight(.bold)).monospacedDigit()
                    Stepper(metric.title, value: $value, in: metric.limits, step: metric.step).labelsHidden()
                    if let guidance = metric.optionalGuidance {
                        Text("Long-term guidance · \(metric.formatted(guidance))", bundle: .module)
                    }
                    if metric == .sleep {
                        Text("After a full week, your goal returns to Sleep need.", bundle: .module)
                    } else {
                        Text("Holds for a week, then adjusts from your value.", bundle: .module)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
            }
            .alert(Text("Couldn’t save goals", bundle: .module), isPresented: $saveFailed) {
                Button(String(localized: "OK", bundle: .module), role: .cancel) {}
            }
            .navigationTitle(metric.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel", bundle: .module)) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save", bundle: .module)) {
                        do {
                            try save(value)
                            dismiss()
                        } catch {
                            saveFailed = true
                        }
                    }
                }
            }
        }
    }
}
#endif
