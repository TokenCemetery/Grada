#if os(iOS)
import GradaDomain
import GradaPresentation
import SwiftUI
import WebKit

/// Connects the user's own Zepp account, whose data is saved for study (#338).
struct ZeppCaptureView: View {
    let capture: any ZeppCapturing
    @State private var host = ZeppHost.eu
    @State private var userID = ""
    @State private var token = ""
    @State private var isSigningIn = false
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        Form {
            if capture.isConnected { status }
            if !capture.isConnected || capture.needsReconnect { signIn }
        }
        .navigationTitle(Text("Zepp (Experimental)", bundle: .module))
        // A first sync takes minutes, and locking the phone pauses it.
        .onChange(of: capture.progress != nil, initial: true) { _, isSyncing in UIApplication.shared.isIdleTimerDisabled = isSyncing }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $isSigningIn) {
            NavigationStack {
                ZeppSignInPage { userID, token in
                    isSigningIn = false
                    connect(userID: userID, token: token)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { isSigningIn = false } label: { Text("Cancel", bundle: .module) }
                    }
                }
            }
        }
    }

    private var status: some View {
        Section {
            LabeledContent(String(localized: "Status", bundle: .module), value: capture.needsReconnect ? String(localized: "Sign-In Expired", bundle: .module) : String(localized: "Connected", bundle: .module))
            LabeledContent(String(localized: "Last Sync", bundle: .module), value: capture.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Not Yet", bundle: .module, comment: "Last sync time when Garmin has never synced"))
            if let progress = capture.progress {
                LabeledContent { ProgressView() } label: { Text(verbatim: progress) }
            }
            if let lastError = capture.lastError, !capture.needsReconnect {
                VStack(alignment: .leading) {
                    Text("Last Sync Failed", bundle: .module)
                    Text(verbatim: lastError.text).font(.caption).foregroundStyle(.red)
                }
            }
            if !capture.needsReconnect {
                Button(String(localized: "Sync Now", bundle: .module)) { Task { await capture.syncNow() } }
                    .disabled(capture.progress != nil)
            }
            Button(String(localized: "Disconnect", bundle: .module), role: .destructive) { capture.disconnect() }
        } footer: {
            Text(capture.needsReconnect
                 ? String(localized: "Zepp no longer accepts the saved sign-in. Sign in again below. Data already downloaded stays.", bundle: .module)
                 : String(localized: "Grada checks Zepp for new data at most every 15 minutes, when the app refreshes, and saves what Zepp returns, unchanged, on this iPhone. No card uses it yet. Disconnecting deletes the token; data already downloaded stays.", bundle: .module))
        }
    }

    @ViewBuilder private var signIn: some View {
        Section {
            Picker(selection: $host) {
                ForEach(ZeppHost.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            } label: { Text("Server", bundle: .module) }
            Button { isSigningIn = true } label: { Text("Sign In on Zepp's Website", bundle: .module) }
            if isChecking { ProgressView() }
            if let error { Text(verbatim: error).foregroundStyle(.red) }
        } footer: {
            Text("Amazfit devices keep their data in Zepp. Zepp's terms don't allow access from other apps, and Zepp may suspend accounts that use it. Grada reads only the user ID and token the website saves after you sign in, never your password.", bundle: .module)
        }
        .disabled(isChecking)
        Section {
            TextField(text: $userID) { Text(verbatim: "userid") }
            SecureField(text: $token) { Text(verbatim: "apptoken") }
            Button { connect(userID: userID, token: token) } label: { Text("Connect", bundle: .module) }
                .disabled(userID.isEmpty || token.isEmpty)
        } header: {
            Text("Or Paste the Cookies", bundle: .module)
        } footer: {
            Text("If signing in doesn't work here, for example with Google, sign in on a computer and copy the userid and apptoken cookies from the browser.", bundle: .module)
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(isChecking)
    }

    private func connect(userID: String, token: String) {
        error = nil
        isChecking = true
        Task {
            do {
                try await capture.connect(host: host, userID: userID, token: token)
                self.userID = ""
                self.token = ""
                Task { await capture.syncNow() }
            } catch { self.error = ZeppFailure.text(for: error) }
            isChecking = false
        }
    }
}

/// Zepp's own sign-in page. Its data store is in memory only and goes with the page.
private struct ZeppSignInPage: UIViewRepresentable {
    static let url = URL(string: "https://user.huami.com/privacy/index.html?platform_app=com.huami.watch.hmwatchmanager#/login")!
    let onSignIn: (_ userID: String, _ token: String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSignIn: onSignIn) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        view.load(URLRequest(url: Self.url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    }

    final class Coordinator: NSObject, WKHTTPCookieStoreObserver {
        private let onSignIn: (String, String) -> Void
        private var isDone = false

        init(onSignIn: @escaping (String, String) -> Void) { self.onSignIn = onSignIn }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task {
                let credentials = ZeppCookies.credentials(in: await cookieStore.allCookies())
                guard !isDone, let credentials else { return }
                isDone = true
                onSignIn(credentials.userID, credentials.token)
            }
        }
    }
}
#endif
