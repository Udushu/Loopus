import Domain
import NightscoutClient
import SwiftUI

/// Site address and read-only token. The token is typed here, saved to the Keychain on connect,
/// and never shown again. "Test connection" saves nothing.
struct ConnectionForm: View {
    @Environment(LiveData.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var siteText = ""
    @State private var token = ""
    @State private var phase = Phase.idle

    enum Phase: Equatable {
        case idle
        case working(String)
        case checked(ConnectionCheck)
        case failed(String)
    }

    private var siteURL: URL? { NightscoutStore.normalizedSiteURL(siteText) }
    private var tokenText: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool {
        siteURL != nil && !tokenText.isEmpty && !isWorking
    }
    private var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    var body: some View {
        Form {
            Section {
                // Verbatim: a string literal is a LocalizedStringKey, whose Markdown turns the URL into a blue link.
                TextField("Nightscout address", text: $siteText, prompt: Text(verbatim: "https://your-site.example"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Nightscout address")
                    .accessibilityIdentifier("siteURL")
                SecureField("Read-only access token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("accessToken")
            } header: {
                Text("Nightscout site")
            } footer: {
                Text("In Nightscout › Admin tools, add a subject with the readable role and copy its access token. Never use your API secret. The token is stored only in this iPhone's Keychain and is not shown again.")
            }
            .plateRows()

            if !siteText.isEmpty, siteURL == nil {
                Section {
                    Text("Enter an https:// address. Plain http is not allowed.")
                        .foregroundStyle(theme.ink2)
                }
                .plateRows()
            }

            Section {
                Button("Test connection") { Task { await test() } }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("testConnection")
                Button("Save and connect") { Task { await connect() } }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("saveConnection")
            } footer: {
                Text("Read-only: Loopus only reads glucose, device status, treatments and profiles. It never writes to Nightscout.")
            }
            .plateRows()

            resultSection
        }
        .plateList()
        .navigationTitle("Connect Nightscout")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var resultSection: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .working(let what):
            Section { HStack { ProgressView(); Text(what).foregroundStyle(theme.ink2) } }.plateRows()
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(theme.ink)
            }
            .plateRows()
            .accessibilityIdentifier("connectionError")
        case .checked(let check):
            Section("Connection works") {
                LabeledContent("Server version", value: check.serverVersion ?? "not reported")
                ForEach(NightscoutCollection.allCases, id: \.self) { c in
                    LabeledContent(c.title, value: check.readable[c] == true ? "readable" : "no access")
                }
                LabeledContent("Newest glucose", value: check.newestEntryAt.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "none received")
                if !check.canReadGlucose {
                    Text("This token cannot read glucose entries. Check the subject's role in Nightscout.")
                        .foregroundStyle(theme.ink2)
                }
            }
            .plateRows()
        }
    }

    private func test() async {
        guard let url = siteURL else { return }
        phase = .working("Testing…")
        do {
            phase = .checked(try await NightscoutStore.check(url: url, token: tokenText))
        } catch {
            phase = .failed(NightscoutStore.describe(error))
        }
    }

    private func connect() async {
        guard let url = siteURL else { return }
        phase = .working("Connecting…")
        do {
            let check = try await NightscoutStore.check(url: url, token: tokenText)
            guard check.canReadGlucose else {
                phase = .checked(check)
                return
            }
            try await store.nightscout.connect(url: url, token: tokenText)
            token = ""
            dismiss()
        } catch {
            phase = .failed(NightscoutStore.describe(error))
        }
    }
}

extension NightscoutCollection {
    var title: String {
        switch self {
        case .entries: "Glucose"
        case .treatments: "Treatments"
        case .devicestatus: "Device status"
        case .profile: "Profiles"
        }
    }
}
