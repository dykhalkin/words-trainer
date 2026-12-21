import SwiftUI

/// Settings of the Lock Screen quiz.
struct RemindersSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var testSent = false
    @State private var wasDenied = false

    private var settings: QuizSettings { store.quizSettings }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Quiz notifications", isOn: binding(\.isOn))
                    if wasDenied || (settings.isOn && !store.quizNotificationsAllowed) {
                        Button("Allow notifications in iOS Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    }
                } footer: {
                    Text("Questions from your words appear silently on the Lock Screen. Press and hold one, then tap your answer. While this is on, the Telegram bot stops sending you reminders.")
                }

                if settings.isOn {
                    schedule
                    Section {
                        Button(testSent ? "Lock your phone now" : "Try one now") {
                            testSent = true
                            Task {
                                await store.sendTestQuiz()
                                try? await Task.sleep(for: .seconds(10))
                                testSent = false
                            }
                        }
                        .disabled(testSent)
                    } footer: {
                        Text("A question arrives in 8 seconds.")
                    }
                }

                Section("Lock Screen widget") {
                    Text("Shows a question under the clock and changes it every 20 minutes. Tap it to answer.")
                    Text("To add it: press and hold the Lock Screen, tap Customise, choose the Lock Screen, tap the area under the clock and pick AiLang.")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                Section("How answers count") {
                    Text("A right answer is light practice and doesn't move the word's next review. A wrong answer brings the word back sooner.")
                        .font(.subheadline)
                }
            }
            .navigationTitle("Lock Screen quiz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { store.refreshQuiz() }
        }
    }

    private var schedule: some View {
        Section {
            Picker("Questions a day", selection: binding(\.perDay)) {
                ForEach([3, 5, 8], id: \.self) { Text("\($0)").tag($0) }
            }
            HStack(spacing: 6) {
                ForEach(Weekday.allCases) { day in
                    let active = settings.days.contains(day)
                    Button { toggle(day) } label: {
                        Text(day.shortLabel)
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(active ? Color.accentColor : Color(.tertiarySystemGroupedBackground))
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .clipShape(.rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            hourPicker("From", binding(\.startHour), excluding: settings.endHour)
            hourPicker("Until", binding(\.endHour), excluding: settings.startHour)
        } header: {
            Text("Schedule")
        } footer: {
            if !store.nextQuizDates.isEmpty {
                Text("Next: " + store.nextQuizDates.map { $0.formatted(.dateTime.weekday().hour().minute()) }.joined(separator: ", "))
            }
        }
    }

    private func hourPicker(_ title: String, _ value: Binding<Int>, excluding other: Int) -> some View {
        Picker(title, selection: value) {
            ForEach((0..<24).filter { $0 != other }, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
    }

    private func toggle(_ day: Weekday) {
        var new = settings
        if new.days.contains(day) { new.days.remove(day) } else { new.days.insert(day) }
        guard !new.days.isEmpty else { return }
        Task { await store.setQuiz(new) }
    }

    private func binding<Value>(_ path: WritableKeyPath<QuizSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: path] },
            set: { value in
                var new = settings
                new[keyPath: path] = value
                Task {
                    await store.setQuiz(new)
                    wasDenied = new.isOn && !settings.isOn
                }
            }
        )
    }
}
