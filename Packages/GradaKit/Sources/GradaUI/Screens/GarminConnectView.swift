#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI

/// Connects Garmin Connect with the user's own Personal API key, for data Garmin's Apple Health sync leaves out.
struct GarminConnectView: View {
    @Environment(\.healthImports) private var imports
    @State private var key = ""
    @State private var progress: String?
    @State private var error: String?

    var body: some View {
        Form {
            if let garmin = imports.garmin {
                if garmin.needsAccountChoice { accountChoice(garmin) }
                if garmin.isConnected { status(garmin) }
                if !garmin.isConnected || garmin.needsReconnect {
                    keyEntry(garmin)
                    guide
                }
            } else {
                Text("Not available with sample data.", bundle: .module).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Text("Garmin Connect", bundle: .module))
    }

    private func status(_ garmin: any GarminConnection) -> some View {
        Section {
            LabeledContent(String(localized: "Status", bundle: .module), value: garmin.needsReconnect ? String(localized: "Key Expired or Deleted", bundle: .module) : String(localized: "Connected", bundle: .module))
            LabeledContent(String(localized: "Last Sync", bundle: .module), value: garmin.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Not Yet", bundle: .module, comment: "Last sync time when Garmin has never synced"))
            if let progress {
                LabeledContent(progress) { ProgressView() }
            }
            if let lastError = garmin.lastError, !garmin.needsReconnect {
                VStack(alignment: .leading) {
                    Text("Last Sync Failed", bundle: .module)
                    Text(lastError.text).font(.caption).foregroundStyle(.red)
                }
            }
            if !garmin.needsReconnect, !garmin.needsAccountChoice {
                Button(String(localized: "Sync Now", bundle: .module)) { sync() }
                    .disabled(progress != nil)
            }
            Button(String(localized: "Disconnect", bundle: .module), role: .destructive) {
                imports.disconnectGarmin()
            }
            .disabled(progress != nil)
        } footer: {
            Text(garmin.needsReconnect
                 ? String(localized: "Garmin no longer accepts the saved key. Create a new one and paste it below. Data already imported stays.", bundle: .module)
                 : String(localized: "Grada checks Garmin for new data at most every 15 minutes, when the app refreshes. Disconnecting deletes the key from this iPhone; data already imported stays.", bundle: .module))
        }
    }

    /// Two accounts' histories must not mix, so nothing is imported until the user answers.
    private func accountChoice(_ garmin: any GarminConnection) -> some View {
        Section {
            Button(String(localized: "Same Account", bundle: .module)) { choose(garmin, isSame: true) }
            Button(String(localized: "Another Account", bundle: .module)) { choose(garmin, isSame: false) }
            if let error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Is This the Same Garmin Account?", bundle: .module)
        } footer: {
            Text("Garmin didn't say whose account the new key belongs to. With the same account, Grada continues its history. With another one, Grada shows only the new account's data; the earlier data stays on this iPhone.", bundle: .module)
        }
        .disabled(progress != nil)
    }

    private func keyEntry(_ garmin: any GarminConnection) -> some View {
        Section {
            SecureField(String(localized: "Personal API Key", bundle: .module), text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(garmin.needsReconnect ? String(localized: "Save New Key", bundle: .module) : String(localized: "Connect", bundle: .module, comment: "Button that connects the Garmin account")) { connect(garmin) }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || progress != nil)
            if let progress, !garmin.isConnected {
                LabeledContent(progress) { ProgressView() }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Garmin's Apple Health sync leaves out overnight HRV, resting heart rate, blood oxygen and respiration. With your own Garmin key, Grada reads them, with sleep, steps and workouts, straight from Garmin Connect. Apple Health data comes first; Garmin fills in what it lacks.", bundle: .module)
                Text("The key stays in this iPhone's Keychain and is sent only to Garmin. Garmin's terms let you use your key in apps you use for yourself, and forbid sharing it with anyone.", bundle: .module)
            }
        }
    }

    private var guide: some View {
        Section(String(localized: "How to Get a Key", bundle: .module)) {
            Label { Text("Open [Personal API Key](https://connect.garmin.com/app/settings/personalApiToken) on Garmin Connect and sign in.", bundle: .module) }
                icon: { Text("1.", bundle: .module).monospacedDigit() }
            Label { Text("Select Create Key, read and accept Garmin's terms, and choose how long the key lasts. When it expires, Grada asks for a new one.", bundle: .module) }
                icon: { Text("2.", bundle: .module).monospacedDigit() }
            Label { Text("Copy the key and paste it above. Garmin shows it only once.", bundle: .module) }
                icon: { Text("3.", bundle: .module).monospacedDigit() }
        }
    }

    /// Imports whatever history is still missing, then the latest days, ignoring the 15-minute wait.
    private func sync() {
        progress = String(localized: "Importing from Garmin…", bundle: .module)
        Task {
            await imports.syncGarmin()
            progress = nil
        }
    }

    private func choose(_ garmin: any GarminConnection, isSame: Bool) {
        error = nil
        progress = String(localized: "Importing from Garmin…", bundle: .module)
        Task {
            do {
                try await garmin.chooseAccount(isSame: isSame)
                await imports.syncGarmin()
            } catch {
                self.error = error.localizedDescription
            }
            progress = nil
        }
    }

    private func connect(_ garmin: any GarminConnection) {
        error = nil
        progress = String(localized: "Checking the key…", bundle: .module)
        Task {
            do {
                try await garmin.connect(key: key)
                key = ""
                guard !garmin.needsAccountChoice else {
                    progress = nil
                    return
                }
                progress = String(localized: "Importing from Garmin…", bundle: .module)
                await imports.syncGarmin()
            } catch {
                self.error = GarminSyncError.Cause(error).text
            }
            progress = nil
        }
    }
}

#Preview {
    NavigationStack { GarminConnectView() }
}
#endif
