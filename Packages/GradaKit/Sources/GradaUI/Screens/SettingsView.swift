#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI
import UniformTypeIdentifiers

/// Every group is a row that opens its own screen, like iOS Settings.
public struct SettingsView: View {
    /// The same URL as the privacy policy in App Store Connect (#108).
    static let privacyPolicy = URL(string: "https://github.com/TokenCemetery/Grada/blob/main/PRIVACY.md")!

    /// "1.3.0 (05d4d4d)": the "Stamp Git Commit" build phase writes the commit, because a build number allows only digits and periods (#307).
    static let version: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        guard let file = Bundle.main.url(forResource: "GitCommit", withExtension: "txt"),
              let commit = try? String(contentsOf: file, encoding: .utf8), !commit.isEmpty else { return version }
        return "\(version) (\(commit))"
    }()

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { ProfileView() } label: { SettingsRow(Text("Profile", bundle: .module), icon: "person.fill", color: .blue) }
                    NavigationLink { GoalsView() } label: { SettingsRow(Text("Goals", bundle: .module), icon: "target", color: .green) }
                    NavigationLink { AppearanceView() } label: { SettingsRow(Text("Appearance", bundle: .module), icon: "sun.max.fill", color: .indigo) }
                    NavigationLink { DataSourcesView() } label: { SettingsRow(Text("Data Sources", bundle: .module), icon: "square.and.arrow.down.fill", color: .orange) }
#if DEBUG && targetEnvironment(simulator)
                    NavigationLink { SimulatorDataView() } label: { SettingsRow(Text("Simulator Data", bundle: .module), icon: "hammer.fill", color: .gray) }
#endif
                }
                Section {
                    Link(destination: Self.privacyPolicy) { SettingsRow(Text("Privacy Policy", bundle: .module), icon: "hand.raised.fill", color: .blue) }
                        .foregroundStyle(.primary)
                } footer: {
                    VStack(spacing: 16) {
                        Text(MedicalNotice.text)
                        Text("Version \(Self.version)", bundle: .module)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.top)
                }
            }
            .tabTitle(Text("Settings", bundle: .module))
            // A grouped list starts with a tall gap the other tabs don't have.
            .contentMargins(.top, 8, for: .scrollContent)
        }
    }
}

/// White symbol on a colored tile, like the iOS Settings app.
private struct SettingsRow: View {
    let title: Text
    let icon: String
    let color: Color

    init(_ title: Text, icon: String, color: Color) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        Label {
            title
        } icon: {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7))
        }
    }
}

/// Light/Dark sits behind a Match System toggle, like iOS Display & Brightness.
private struct AppearanceView: View {
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system
    @AppStorage(SettingsKey.colorBlindPalette) private var colorBlind = false
    @Environment(\.colorScheme) private var colorScheme

    private var matchesSystem: Binding<Bool> {
        Binding {
            appearance == .system
        } set: { matches in
            // Start on the look already on screen, so turning the toggle off doesn't flip the app.
            appearance = matches ? .system : (colorScheme == .dark ? .dark : .light)
        }
    }

    var body: some View {
        Form {
            Section(String(localized: "Theme", bundle: .module)) {
                Toggle(String(localized: "Match System", bundle: .module), isOn: matchesSystem.animation())
                if appearance != .system {
                    Picker(String(localized: "Appearance", bundle: .module), selection: $appearance) {
                        Text("Light", bundle: .module, comment: "Appearance option: light mode").tag(Appearance.light)
                        Text("Dark", bundle: .module, comment: "Appearance option: dark mode").tag(Appearance.dark)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            LanguageSection()
            Section {
                Toggle(String(localized: "Color-Blind Palette", bundle: .module), isOn: $colorBlind)
            } header: {
                Text("Accessibility", bundle: .module)
            } footer: {
                Text("Ratings on cards, widgets and Calendar days use blue, orange and dark instead of green, yellow and red.", bundle: .module)
            }
        }
        .navigationTitle(Text("Appearance", bundle: .module))
    }
}

/// Grada's own language, stored where iOS keeps the per-app language from Settings › Grada › Language, so the two
/// stay in step. Bundles load their strings at launch, so a change applies the next time Grada opens (#190).
private struct LanguageSection: View {
    private static let key = "AppleLanguages"
    /// The app's own choice; nil follows the device. `UserDefaults.standard` would also return the global list.
    @State private var chosen: String? = Self.storedLanguage()

    private static func storedLanguage() -> String? {
        guard let domain = Bundle.main.bundleIdentifier else { return nil }
        return (UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String])?.first
    }

    /// Each language named in itself, as iOS lists them.
    private static let languages: [(code: String, name: String)] = Bundle.main.localizations
        .filter { $0 != "Base" }
        .map { code in
            let locale = Locale(identifier: code)
            return (code, locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    private var usesSystem: Binding<Bool> {
        Binding {
            chosen == nil
        } set: { uses in
            // Start on the language already on screen, so turning the toggle off changes nothing yet.
            chosen = uses ? nil : (Bundle.main.preferredLocalizations.first ?? "en")
        }
    }

    var body: some View {
        Section {
            Toggle(String(localized: "Use System", bundle: .module), isOn: usesSystem.animation())
            if let chosen {
                Picker(String(localized: "Language", bundle: .module), selection: Binding { chosen } set: { self.chosen = $0 }) {
                    ForEach(Self.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
                }
            }
        } header: {
            Text("Language", bundle: .module)
        } footer: {
            Text("Grada switches to the new language the next time it opens.", bundle: .module)
        }
        .onChange(of: chosen) {
            if let chosen {
                UserDefaults.standard.set([chosen], forKey: Self.key)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.key)
            }
        }
    }
}

/// Where Grada's data comes from: a screen per source to set it up, their order, and what each one sent (#340).
struct DataSourcesView: View {
    @Environment(\.healthImports) private var imports
    @Environment(\.zeppCapture) private var zeppCapture
    @State private var connections: [HealthSourceConnection] = []

    var body: some View {
        Form {
            if !imports.unopenedSources.isEmpty {
                Section {
                    Text("Grada couldn't open its stored data from \(imports.unopenedSources.map(\.text).formatted(.list(type: .and))). Nothing new is imported from there for now. Close Grada and open it again.", bundle: .module)
                        .foregroundStyle(.red)
                }
            }
            Section {
                NavigationLink { AppleHealthView() } label: { SettingsRow(Text("Apple Health", bundle: .module), icon: "heart.fill", color: .pink) }
                NavigationLink { GarminConnectView() } label: { SettingsRow(Text("Garmin Connect", bundle: .module), icon: "arrow.triangle.2.circlepath", color: .teal) }
                NavigationLink { ImportFilesView() } label: { SettingsRow(Text("FIT Files", bundle: .module), icon: "applewatch", color: .blue) }
                if let zeppCapture {
                    NavigationLink { ZeppCaptureView(capture: zeppCapture) } label: { SettingsRow(Text("Zepp (Experimental)", bundle: .module), icon: "testtube.2", color: .orange) }
                }
            } footer: {
                Text("Grada reads from Apple Health. To include Garmin, Oura or other devices, turn on Apple Health sync in their apps, import their FIT files, or connect Garmin directly.", bundle: .module)
            }
            if connections.count > 1 {
                Section {
                    NavigationLink(String(localized: "Priority", bundle: .module)) { SourcePriorityView(connections: connections) }
                } footer: {
                    Text("Choose which source Grada uses first for each kind of data when several have the same day.", bundle: .module)
                }
            }
            Section {
                NavigationLink(String(localized: "Data by Type", bundle: .module)) { DataByTypeView() }
            }
        }
        .navigationTitle(Text("Data Sources", bundle: .module))
        // Runs again on the way back, so Priority appears once a second source is set up.
        .task { connections = imports.connectionsInUse() }
    }
}

/// Each kind of data Grada reads, and the apps and devices it came from, like Health's Data Sources & Access.
private struct DataByTypeView: View {
    @Environment(\.healthSource) private var source
    @State private var origins: [DataKind: [DataOrigin]]?

    var body: some View {
        Form {
            if let origins {
                ForEach(DataKind.allCases) { kind in
                    Section(kind.title) {
                        if let list = origins[kind] {
                            ForEach(list, id: \.name) { origin in
                                LabeledContent(origin.name, value: OriginsView.lastDay(origin.lastDay))
                            }
                        } else {
                            Text("No data yet", bundle: .module).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Text("Mindful Minutes", bundle: .module)
                    Text("Time in Daylight", bundle: .module)
                    Text("Alcoholic Beverages", bundle: .module)
                    Text("Caffeine", bundle: .module)
                } header: {
                    Text("Journal Suggestions", bundle: .module)
                } footer: {
                    Text("Read from Apple Health when Journal shows a day, to suggest tags. Grada doesn't store them.", bundle: .module)
                }
                Section {
                    Text("Menstrual Flow", bundle: .module)
                    Text("Basal Body Temperature", bundle: .module)
                    Text("Ovulation Test Result", bundle: .module)
                    Text("Cervical Mucus Quality", bundle: .module)
                } header: {
                    Text("Cycle", bundle: .module)
                } footer: {
                    Text("Read from Apple Health when Calendar or Journal shows a day, and only with Female as your sex in Profile or Apple Health. Grada doesn't store them.", bundle: .module)
                }
                Section {} footer: {
                    Text("When several apps record the same readings, Grada uses the one that recorded the most days in the last month, and one app per night for sleep. Apple Health combines totals such as steps by the order set in the Health app's Data Sources & Access.", bundle: .module)
                }
            }
        }
        .navigationTitle(Text("Data by Type", bundle: .module))
        .task { origins = (try? await source.origins()) ?? [:] }
    }
}

/// The order of sources per `SourceGroup` (#277). The first source with data for a day is used; the ones below fill
/// the days it lacks.
private struct SourcePriorityView: View {
    let connections: [HealthSourceConnection]
    @Environment(\.healthImports) private var imports
    @State private var orders: [SourceGroup: [String]] = [:]

    var body: some View {
        List {
            ForEach(SourceGroup.allCases) { group in
                Section {
                    ForEach(orders[group] ?? [], id: \.self) { id in
                        Text(connections.first { $0.id == id }?.name.text ?? id)
                    }
                    .onMove { from, to in move(group, from: from, to: to) }
                } header: {
                    Text(group.title)
                } footer: {
                    Text(group.contents.formatted(.list(type: .and)))
                }
            }
            Section {} footer: {
                Text("For each day, Grada uses the first source in the list that has data; the ones below fill the days it doesn't. A night's sleep always comes from one source. Changes apply right away.", bundle: .module)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(Text("Priority", bundle: .module))
        .onAppear {
            let ids = connections.map(\.id)
            orders = Dictionary(uniqueKeysWithValues: SourceGroup.allCases.map {
                ($0, SourcePriority.order($0, of: ids, defaults: .standard))
            })
        }
    }

    private func move(_ group: SourceGroup, from: IndexSet, to: Int) {
        orders[group, default: []].move(fromOffsets: from, toOffset: to)
        SourcePriority.set(orders[group]!, for: group, defaults: .standard)
        imports.priorityChanged()
    }
}

/// Where to manage what Grada reads from Apple Health, and its whole history imported again, for data the first
/// import missed (#259).
struct AppleHealthView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.healthImports) private var imports
    @State private var outcome: Bool?

    var body: some View {
        Form {
            Section {
                Button(String(localized: "Open Health App", bundle: .module)) {
                    if let url = URL(string: "x-apple-health://") { openURL(url) }
                }
            } footer: {
                Text("Manage what Grada can read in Health › Sharing › Apps.", bundle: .module)
            }
            Section {
                Button(String(localized: "Import All History Again", bundle: .module)) { reimport() }
                    .disabled(!imports.canReimportAppleHealth || imports.historyProgress != nil)
                if let progress = imports.historyProgress {
                    VStack(alignment: .leading) {
                        Text("Importing your \(imports.historySource ?? "Apple Health") history", bundle: .module)
                        ProgressView(value: progress)
                    }
                } else if outcome == true {
                    Text("Imported all Apple Health history.", bundle: .module).foregroundStyle(.secondary)
                } else if outcome == false {
                    Text("Apple Health returned no data. Allow Grada to read it in Health › Sharing › Apps › Grada, then try again.", bundle: .module)
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("Grada imports Apple Health's history once, on first launch, then only new data. If older data is missing, for example after allowing more types in Health or after a new device synced its history, import it all again. Days already imported are updated as it goes, and it can take several minutes.", bundle: .module)
            }
        }
        .navigationTitle(Text("Apple Health", bundle: .module))
    }

    private func reimport() {
        outcome = nil
        // Not tied to the screen: the import keeps going if the user leaves, and Home shows its progress.
        Task { outcome = await imports.reimportAppleHealth() }
    }
}

/// Imports FIT files from watches whose Apple Health sync leaves data out, such as Garmin's overnight HRV.
private struct ImportFilesView: View {
    @Environment(\.healthImports) private var imports
    @State private var isPicking = false
    @State private var isImporting = false
    @State private var result: FITImport?
    @State private var error: String?

    /// Folders let the user pick an unzipped Garmin export as a whole.
    private static let types: [UTType] = [UTType(filenameExtension: "fit") ?? .data, .folder]

    var body: some View {
        Form {
            Section {
                Button(String(localized: "Choose Files or Folder", bundle: .module)) { isPicking = true }
                    .disabled(isImporting || !imports.canImport || imports.unopenedSources.contains(.fitFiles))
                if isImporting {
                    LabeledContent(String(localized: "Reading files…", bundle: .module)) { ProgressView() }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                Text("Garmin, COROS, Polar and Suunto devices record workouts in FIT files. Import them to bring in data their Apple Health sync leaves out. Files are kept on this iPhone and never uploaded, and importing the same files again changes nothing.", bundle: .module)
            }
            if let result {
                Section {
                    LabeledContent(String(localized: "Workouts", bundle: .module), value: "\(result.workouts.count)")
                    LabeledContent(String(localized: "Nights of Sleep", bundle: .module), value: "\(result.sleepNights.count)")
                    LabeledContent(String(localized: "Nights with HRV", bundle: .module), value: "\(result.overnight.filter { $0.hrv != nil }.count)")
                    LabeledContent(String(localized: "Days with Resting Heart Rate", bundle: .module), value: "\(result.restingHeartRate.count)")
                } header: {
                    Text("Last Import", bundle: .module)
                } footer: {
                    Text(result.filesRead == 1 ? String(localized: "Read 1 file.", bundle: .module) : String(localized: "Read \(result.filesRead) files.", bundle: .module))
                }
                if !result.failures.isEmpty {
                    Section(String(localized: "Couldn't Read", bundle: .module)) {
                        ForEach(Array(result.failures.enumerated()), id: \.offset) { _, failure in
                            VStack(alignment: .leading) {
                                Text(failure.file)
                                Text(failure.reason.text).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                ForEach(Self.guides, id: \.service) { guide in
                    DisclosureGroup(guide.service) {
                        ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                            Label { step } icon: { Text("\(index + 1).", bundle: .module).monospacedDigit() }
                        }
                    }
                }
            } header: {
                Text("How to Get FIT Files", bundle: .module)
            } footer: {
                Text("Exports hold workouts. Sleep, overnight HRV and resting heart rate are read from Garmin watches' own daily FIT files when you have them; Garmin's account export may not include them.", bundle: .module)
            }
        }
        .navigationTitle(Text("FIT Files", bundle: .module))
        .fileImporter(isPresented: $isPicking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { picked in
            switch picked {
            case .success(let urls) where !urls.isEmpty: importFiles(urls)
            case .success: break
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    /// The services from #85 that export FIT files. Steps from their support pages; Garmin's from third-party guides.
    /// Steps are Markdown, so links open the export pages.
    private static let guides: [(service: String, steps: [Text])] = [
        ("Garmin", [
            Text("On [Garmin Connect](https://connect.garmin.com/app/activities), open an activity, click the gear icon and choose Export Original. Garmin Connect on iPhone can't export files.", bundle: .module),
            Text("For your whole history, request an export in [Account › Data Management › Export Your Data](https://www.garmin.com/account/datamanagement/exportdata/). Garmin emails a link, which can take several days.", bundle: .module),
            Text("Unzip the download in the Files app. In a full export, the FIT files are in zip files inside DI_CONNECT › DI-Connect-Uploaded-Files; unzip those too.", bundle: .module),
            Text("Choose the .fit files, or the unzipped folder.", bundle: .module),
        ]),
        ("COROS", [
            Text("For one activity: in the COROS app, open it under Activities, tap ⋯, choose Export Data, then .FIT, and save it to Files.", bundle: .module),
            Text("For your whole history: open [Activity List on COROS Training Hub](https://t.coros.com/admin/views/activities), choose Export Data and pick .FIT. COROS emails the files.", bundle: .module),
            Text("Unzip them in the Files app if they arrive zipped, then choose them here.", bundle: .module),
        ]),
        ("Polar", [
            Text("Open your [Polar Flow diary](https://flow.polar.com/diary) and click a training session.", bundle: .module),
            Text("Open the Export menu and choose FIT file. Sessions export one at a time.", bundle: .module),
            Text("Save the file to Files, then choose it here.", bundle: .module),
        ]),
        ("Suunto", [
            Text("In the Suunto app, open a workout and tap ⋯.", bundle: .module),
            Text("Export it as a FIT file and save it to Files. Workouts export one at a time.", bundle: .module),
            Text("Choose the file here.", bundle: .module),
        ]),
    ]

    private func importFiles(_ urls: [URL]) {
        isImporting = true
        error = nil
        Task {
            do { result = try await imports.importFiles(urls) } catch { self.error = error.localizedDescription }
            isImporting = false
        }
    }
}

/// Values from Apple Health, which are changed there. Birth date and sex it doesn't provide can be entered
/// and saved here instead (#99).
private struct ProfileView: View {
    @Environment(HomeModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var profile: HealthProfile?
    /// Which values Apple Health provides; nil until checked.
    @State private var provided: (age: Bool, sex: Bool)?
    @AppStorage(EnteredProfile.birthDateKey) private var savedBirthDate: Double = 0
    @AppStorage(EnteredProfile.sexKey) private var savedSex = ""
    @AppStorage(EnteredProfile.nameKey) private var name = ""
    @State private var birthDate = Date.now
    @State private var sex = ""
    /// Whether the user picked a birth date: with none saved, the picker starts at a placeholder that mustn't be
    /// saved as theirs (#169).
    @State private var pickedBirthDate = false
    /// Set once the entries are filled in, so coming back to the app doesn't reset unsaved ones.
    @State private var entriesLoaded = false

    var body: some View {
        Form {
            Section {
                TextField(String(localized: "Your Name", bundle: .module), text: $name)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            } footer: {
                Text("Notifications greet you by it. Kept on this device.", bundle: .module)
            }
            profileSection
            if let provided, !provided.age || !provided.sex {
                entrySection(provided)
            }
            Section {
                NavigationLink(String(localized: "Sleep Schedule", bundle: .module)) { SleepScheduleView() }
            } footer: {
                Text("Your bedtime and wake-up, and the morning and evening report notifications.", bundle: .module)
            }
        }
        .navigationTitle(Text("Profile", bundle: .module))
        // Re-read when coming back from the Health app, where the user may have just changed them.
        .task(id: scenePhase) {
            if scenePhase == .active { await load() }
        }
    }

    private func load() async {
        profile = await model.loadProfile()
        provided = model.sourcesProvideProfile()
        guard !entriesLoaded else { return }
        entriesLoaded = true
        birthDate = savedBirthDate != 0 ? Date(timeIntervalSince1970: savedBirthDate)
            : Calendar.current.date(byAdding: .year, value: -30, to: .now)!
        sex = savedSex
    }

    /// Only the values Apple Health doesn't provide; nothing is kept until Save.
    private func entrySection(_ provided: (age: Bool, sex: Bool)) -> some View {
        let birthDateChanged = !provided.age
            && (savedBirthDate == 0 ? pickedBirthDate : birthDate.timeIntervalSince1970 != savedBirthDate)
        let sexChanged = !provided.sex && sex != savedSex
        return Section {
            if !provided.age {
                DatePicker(String(localized: "Birth Date", bundle: .module), selection: Binding { birthDate } set: { birthDate = $0; pickedBirthDate = true },
                           in: ...Date.now, displayedComponents: .date)
            }
            if !provided.sex {
                Picker(String(localized: "Sex", bundle: .module), selection: $sex) {
                    Text("Not Set", bundle: .module).tag("")
                    Text("Female", bundle: .module).tag(BiologicalSex.female.rawValue)
                    Text("Male", bundle: .module).tag(BiologicalSex.male.rawValue)
                }
            }
            Button(String(localized: "Save", bundle: .module)) {
                if birthDateChanged { savedBirthDate = birthDate.timeIntervalSince1970 }
                if sexChanged { savedSex = sex }
                Task { profile = await model.loadProfile() }
            }
            .disabled(!birthDateChanged && !sexChanged)
        } header: {
            Text("Not in Apple Health", bundle: .module)
        } footer: {
            Text("Grada can't read these from Apple Health, for example when your data comes from Garmin or FIT files. What you save is used instead and kept on this device.", bundle: .module)
        }
    }

    private var profileSection: some View {
        Section {
            LabeledContent(String(localized: "Age", bundle: .module), value: profile.map { $0.age.map { "\($0)" } ?? String(localized: "Not available", bundle: .module) } ?? "…")
            LabeledContent(String(localized: "Sex", bundle: .module), value: profile.map { $0.sex.map { $0 == .female ? String(localized: "Female", bundle: .module) : String(localized: "Male", bundle: .module) } ?? String(localized: "Not available", bundle: .module) } ?? "…")
            LabeledContent(String(localized: "Max Heart Rate", bundle: .module)) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(profile?.maxHeartRate.map { String(localized: "\(Int($0.rounded())) bpm", bundle: .module) } ?? "–")
                    if let source = profile?.maxHeartRateSource {
                        Text(source == .age ? String(localized: "208 − 0.7 × age", bundle: .module) : String(localized: "Highest recorded", bundle: .module)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent(String(localized: "Resting Heart Rate", bundle: .module)) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(profile?.restingHeartRate.map { String(localized: "\(Int($0.rounded())) bpm", bundle: .module) } ?? "–")
                    if profile?.restingHeartRate != nil {
                        Text("7-day average", bundle: .module).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent(String(localized: "Sleep Need", bundle: .module), value: profile?.sleepNeed.map(DurationText.hoursMinutes) ?? "…")
        } footer: {
            if let provided, !provided.age || !provided.sex {
                Text("Used for Resources, Health age and Sleep need. Read from Apple Health where it's allowed: add your birth date and sex in Health › your picture › Health Details, then allow Grada to read them in Health › Sharing › Apps › Grada, or save them below.", bundle: .module)
            } else {
                Text("Used for Resources, Health age and Sleep need. Read from Apple Health; change them there.", bundle: .module)
            }
        }
    }
}

#Preview {
    SettingsView()
        .environment(HomeModel(source: SampleDataSource()))
}

#if DEBUG && targetEnvironment(simulator)
/// Fills the simulator's Apple Health with sample data. Not in device or release builds.
private struct SimulatorDataView: View {
    @Environment(\.healthImports) private var imports
    @Environment(\.healthSeeder) private var seeder
    @State private var status: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                Button(String(localized: "Add 90 Days of Sample Data", bundle: .module)) { run { try await seed(days: 90) } }
                Button(String(localized: "Add 2 Years of Sample Data", bundle: .module)) { run { try await seed(days: 730) } }
                Button(String(localized: "Add 3 Years of Sample Data", bundle: .module)) { run { try await seed(days: 1_095) } }
                Button(String(localized: "Remove Sample Data", bundle: .module), role: .destructive) {
                    run {
                        status = "Removing…"
                        try await seeder?.removeSampleData()
                        await reimport()
                    }
                }
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Writes to the simulator's Apple Health, then imports it again. Only in simulator test builds. Tapping Add twice adds the data twice.", bundle: .module)
            }
            .disabled(isWorking)
        }
        .navigationTitle(Text("Simulator Data", bundle: .module))
    }

    private func seed(days: Int) async throws {
        let clock = ContinuousClock()
        let seeding = try await clock.measure {
            try await seeder?.seed(days: days) { status = "Adding sample data… \(Int($0 * 100))%" }
        }
        await reimport(after: "Added in \(Self.seconds(seeding)).")
    }

    /// Times the full history import, the same work a new user's first launch does.
    private func reimport(after previousStep: String? = nil) async {
        status = "Importing…"
        let importing = await ContinuousClock().measure {
            await imports.reimportHistory()
        }
        status = ["Done.", previousStep, "Imported in \(Self.seconds(importing))."]
            .compactMap { $0 }.joined(separator: " ")
    }

    private static func seconds(_ duration: Duration) -> String {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
    }

    private func run(_ work: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do { try await work() } catch { status = error.localizedDescription }
            isWorking = false
        }
    }
}
#endif
#endif
