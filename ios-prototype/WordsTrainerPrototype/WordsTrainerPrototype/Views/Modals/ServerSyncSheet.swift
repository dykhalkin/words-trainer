import SwiftUI

struct ServerSyncSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draftConfig = ServerConnectionConfig()
    @State private var showToken = false
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Connect to Server Backend", isOn: $draftConfig.useServerBackend)
                } footer: {
                    Text("When enabled, decks, cards, and statistics live on your PostgreSQL server. Everything is cached on device so Practice and Quick work offline and sync automatically when back online.")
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
                                TextField("Bearer Token (OWNER_API_TOKEN)", text: $draftConfig.bearerToken)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                SecureField("Bearer Token (OWNER_API_TOKEN)", text: $draftConfig.bearerToken)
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
                        Text("Server Connection")
                    } footer: {
                        Text("Use your Mac's LAN or Tailscale IP (with port :8080). Do not use 127.0.0.1 on a physical iPhone.")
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
            .navigationTitle("Server & Offline Sync")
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
}
