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
                if garmin.isConnected { status(garmin) }
                if !garmin.isConnected || garmin.needsReconnect {
                    keyEntry(garmin)
                    guide
                }
            } else {
                Text("Not available with sample data.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Garmin Connect")
    }

    private func status(_ garmin: any GarminConnection) -> some View {
        Section {
            LabeledContent("Status", value: garmin.needsReconnect ? String(localized: "Key Expired or Deleted") : String(localized: "Connected"))
            LabeledContent("Last Sync", value: garmin.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Not Yet", comment: "Last sync time when Garmin has never synced"))
            if let progress {
                LabeledContent(progress) { ProgressView() }
            }
            if let lastError = garmin.lastError, !garmin.needsReconnect {
                VStack(alignment: .leading) {
                    Text("Last Sync Failed")
                    Text(lastError.text).font(.caption).foregroundStyle(.red)
                }
            }
            if !garmin.needsReconnect {
                Button("Sync Now") { sync() }
                    .disabled(progress != nil)
            }
            Button("Disconnect", role: .destructive) {
                imports.disconnectGarmin()
            }
            .disabled(progress != nil)
        } footer: {
            Text(garmin.needsReconnect
                 ? String(localized: "Garmin no longer accepts the saved key. Create a new one and paste it below. Data already imported stays.")
                 : String(localized: "Grada checks Garmin for new data at most every 15 minutes, when the app refreshes. Disconnecting deletes the key from this iPhone; data already imported stays."))
        }
    }

    private func keyEntry(_ garmin: any GarminConnection) -> some View {
        Section {
            SecureField("Personal API Key", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(garmin.needsReconnect ? String(localized: "Save New Key") : String(localized: "Connect", comment: "Button that connects the Garmin account")) { connect(garmin) }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || progress != nil)
            if let progress, !garmin.isConnected {
                LabeledContent(progress) { ProgressView() }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("Garmin's Apple Health sync leaves out overnight HRV, resting heart rate, blood oxygen and respiration. With your own Garmin key, Grada reads them, with sleep, steps and workouts, straight from Garmin Connect. Apple Health data comes first; Garmin fills in what it lacks.")
                .textCase(nil)
        } footer: {
            Text("The key stays in this iPhone's Keychain and is sent only to Garmin. Garmin's terms let you use your key in apps you use for yourself, and forbid sharing it with anyone.")
        }
    }

    private var guide: some View {
        Section("How to Get a Key") {
            Label { Text("Open [Personal API Key](https://connect.garmin.com/app/settings/personalApiToken) on Garmin Connect and sign in.") }
                icon: { Text("1.").monospacedDigit() }
            Label { Text("Select Create Key, read and accept Garmin's terms, and choose how long the key lasts. When it expires, Grada asks for a new one.") }
                icon: { Text("2.").monospacedDigit() }
            Label { Text("Copy the key and paste it above. Garmin shows it only once.") }
                icon: { Text("3.").monospacedDigit() }
        }
    }

    /// Imports whatever history is still missing, then the latest days, ignoring the 15-minute wait.
    private func sync() {
        progress = String(localized: "Importing from Garmin…")
        Task {
            await imports.syncGarmin()
            progress = nil
        }
    }

    private func connect(_ garmin: any GarminConnection) {
        error = nil
        progress = String(localized: "Checking the key…")
        Task {
            do {
                try await garmin.connect(key: key)
                key = ""
                progress = String(localized: "Importing from Garmin…")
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
