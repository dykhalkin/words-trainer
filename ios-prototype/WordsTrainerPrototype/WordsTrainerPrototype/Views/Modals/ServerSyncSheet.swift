import SwiftUI

struct ServerSyncSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draftConfig = ServerConnectionConfig()
    @State private var showToken = false
    @State private var code = ""
    @State private var isConnecting = false
    @State private var connectError: String?
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code, e.g. ABCD-2345", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textContentType(.oneTimeCode)
                        .font(.body.monospaced())
                        .onSubmit(connect)
                    Button(action: connect) {
                        HStack {
                            if isConnecting {
                                ProgressView().padding(.trailing, 4)
                            }
                            Text(isConnecting ? "Connecting…" : "Connect")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || isConnecting)
                    if let connectError {
                        Text(connectError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Connect with Telegram")
                } footer: {
                    Text("Send /app to the Telegram bot, tap “Get code” and enter the code here. You can disconnect this device in the same place.")
                }

                Section {
                    Toggle("Use my account", isOn: $draftConfig.useServerBackend)
                } footer: {
                    Text("Your words and progress sync with the Telegram bot. Practice and Quick also work offline. Turn this off to see demo data.")
                }

                if draftConfig.useServerBackend {
                    Section {
                        TextField("e.g. http://192.168.0.10:8080", text: $draftConfig.baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if let resolved = draftConfig.normalizedBaseURL {
                            Text("Endpoint: \(resolved.absoluteString)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            if showToken {
                                TextField("Access token", text: $draftConfig.bearerToken)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                SecureField("Access token", text: $draftConfig.bearerToken)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                            Button {
                                showToken.toggle()
                            } label: {
                                Image(systemName: showToken ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            isTesting = true
                            testStatusMessage = nil
                            testSucceeded = nil
                            let cfg = draftConfig
                            Task {
                                let result = await store.testServerConnection(cfg)
                                isTesting = false
                                switch result {
                                case .success(let msg):
                                    testSucceeded = true
                                    testStatusMessage = msg
                                case .failure(let err):
                                    testSucceeded = false
                                    testStatusMessage = err.localizedDescription
                                }
                            }
                        } label: {
                            HStack {
                                if isTesting {
                                    ProgressView().padding(.trailing, 4)
                                }
                                Text(isTesting ? "Testing connection…" : "Test Connection (/health)")
                                    .font(.subheadline)
                            }
                        }
                        .disabled(draftConfig.normalizedBaseURL == nil || isTesting)

                        if let msg = testStatusMessage {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: (testSucceeded ?? false) ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle((testSucceeded ?? false) ? .green : .red)
                                Text(msg)
                                    .font(.caption)
                                    .foregroundStyle((testSucceeded ?? false) ? Color.primary : Color.red)
                            }
                        }
                    } header: {
                        Text("Server (advanced)")
                    } footer: {
                        Text("You don't need this if you connected with a code.")
                    }

                    if let allowed = store.tutorReviewAllowed {
                        Section {
                            Toggle("Allow tutor reviews", isOn: Binding(
                                get: { allowed },
                                set: { newValue in Task { await store.setTutorReview(newValue) } }
                            ))
                            .disabled(store.isSavingTutorReview)
                            if let error = store.tutorReviewError {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        } header: {
                            Text("Help improve the tutor")
                        } footer: {
                            Text("If you agree, the owner of this service and an AI model may read your future conversations with the tutor to find its mistakes. Your account name, email addresses, links and long numbers are hidden first. Other things you say about yourself stay readable. This is optional, and you can stop at any time.")
                        }
                    }

                    Section("Sync Status") {
                        if let name = store.learnerName {
                            LabeledContent("Learner", value: name)
                        }
                        LabeledContent("Loaded cards", value: "\(store.cards.count)")
                        LabeledContent("Queued offline events", value: "\(store.outbox.totalCount)")
                        if let synced = store.lastSyncedAt {
                            LabeledContent("Last synced", value: synced.formatted(date: .omitted, time: .shortened))
                        }
                        if store.connectionConfig.isConfigured {
                            LabeledContent("Server AI Grader", value: store.serverAIGradingAvailable ? "Available" : "Unavailable")
                        }
                        if let err = store.lastSyncError {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Last sync error", systemImage: "wifi.exclamationmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }

                        Button {
                            store.saveServerConfig(draftConfig, autoSync: false)
                            Task {
                                await store.syncWithServer()
                            }
                        } label: {
                            HStack {
                                if store.isSyncing {
                                    ProgressView().padding(.trailing, 4)
                                }
                                Text(store.isSyncing ? "Syncing…" : "Save & Sync Now")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .disabled(!draftConfig.isConfigured || store.isSyncing)
                    }
                }
            }
            .navigationTitle("Account & Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.saveServerConfig(draftConfig)
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftConfig = store.connectionConfig
            }
        }
    }

    private func connect() {
        guard !isConnecting, !code.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isConnecting = true
        connectError = nil
        Task {
            defer { isConnecting = false }
            do {
                try await store.connect(code: code, deviceName: UIDevice.current.name, config: draftConfig)
                dismiss()
            } catch {
                connectError = error.localizedDescription
            }
        }
    }
}
