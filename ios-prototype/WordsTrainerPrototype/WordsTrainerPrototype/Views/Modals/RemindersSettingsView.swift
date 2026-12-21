import SwiftUI

struct RemindersSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ReminderSettings = ReminderSettings()
    @State private var showConfirmAlert = false

    private var hasUnsavedChanges: Bool {
        draft != store.reminderSettings
    }

    var body: some View {
        NavigationStack {
            Form {
                if hasUnsavedChanges {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Unconfirmed changes", systemImage: "exclamationmark.circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text("Mode: \(draft.mode.rawValue) · Window: \(draft.windowFormatted) · \(draft.frequencyLabel) (max \(draft.dailyMax)/day). Changing settings cancels current planned reminders.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                Button("Confirm & Apply") {
                                    showConfirmAlert = true
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Revert") {
                                    draft = store.reminderSettings
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Schedule") {
                    Picker("Mode", selection: $draft.mode) {
                        ForEach(ReminderMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("Time Zone", value: draft.timeZoneName)

                    // Active weekdays
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Active days")
                            .font(.subheadline)
                        HStack(spacing: 6) {
                            ForEach(Weekday.allCases) { day in
                                let active = draft.activeDays.contains(day)
                                Button {
                                    if active && draft.activeDays.count > 1 {
                                        draft.activeDays.remove(day)
                                    } else {
                                        draft.activeDays.insert(day)
                                    }
                                } label: {
                                    Text(day.shortLabel)
                                        .font(.caption2.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(active ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                                        .foregroundStyle(active ? Color.white : Color.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Stepper("Start: \(String(format: "%02d:00", draft.startHour))", value: $draft.startHour, in: 0...23)
                    Stepper("End: \(String(format: "%02d:00", draft.endHour))", value: $draft.endHour, in: 0...23)

                    Picker("Minimum gap", selection: $draft.gapHours) {
                        Text("Every 2 hours").tag(2)
                        Text("Every 3 hours").tag(3)
                        Text("Every 4 hours").tag(4)
                        Text("Every 6 hours").tag(6)
                        Text("Once a day").tag(24)
                    }

                    LabeledContent("Daily maximum", value: "\(draft.dailyMax) / day (cap 6)")
                }

                Section {
                    if store.plannedReminders.isEmpty {
                        Text(store.reminderSettings.mode == .off ? "Reminders are turned off." : "No reminders currently planned.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.plannedReminders) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(item.dayLabel) · \(item.timeLabel)")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    LanguageBadge(language: item.languageHint, showLevel: false)
                                }
                                Text(item.previewText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Button {
                        store.replanReminders()
                    } label: {
                        Label("Replan Next 48 Hours", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.reminderSettings.mode == .off)
                } header: {
                    Text("Upcoming Planned Times")
                } footer: {
                    Text("Last reminder outcome: \(store.lastReminderOutcome)")
                }

                Section("Monday Weekly Digest (Preview)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Weekly Focus · Last 7 Days")
                            .font(.subheadline.weight(.semibold))
                        Text("Strongest consistency in Spanish A1 (90% recognition). In German B1, watch reflexive verb government («sich verlassen auf Akk») and single-letter umlaut slips («grundsätzlich»).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                draft = store.reminderSettings
            }
            .alert("Apply Reminder Changes?", isPresented: $showConfirmAlert) {
                Button("Apply") {
                    store.applyReminderSettings(draft)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Mode: \(draft.mode.rawValue)\nWindow: \(draft.windowFormatted)\nFrequency: \(draft.frequencyLabel) (max \(draft.dailyMax)/day)\n\nAll currently planned reminders will be cancelled and rebuilt.")
            }
        }
    }
}
