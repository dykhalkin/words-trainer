import SwiftUI

struct HowItWorksView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    guideSection(
                        title: "1. Recall Beats Recognition",
                        body: "New and recently missed cards start with 4-option recognition. Once familiar, cards advance only when you actively recall and type them in the target language."
                    )
                    guideSection(
                        title: "2. Spaced Repetition & Every 4th New",
                        body: "Exact recalls grow intervals: 1 day → 3 days → ~8 days → ~3 weeks → months. In Practice, due cards are the backbone and every 4th exercise brings in a new card. Intervals are guidance, never deadlines."
                    )
                    guideSection(
                        title: "3. Fair Grading & Honest Progress",
                        body: "If you answer with a natural synonym (like «verfügbar» for «zugänglich»), it counts as «Fits» in the session, explains the difference, offers a 3-exercise Contrast drill, and keeps the original card's review date unchanged."
                    )
                    guideSection(
                        title: "4. Skips & Failures Are Never Errors",
                        body: "Skipping, AI downtime, or a grader disagreement never penalizes your progress or resets your streak. Core choice and exact recall always work offline."
                    )
                    guideSection(
                        title: "5. Multiple Languages at Different Levels",
                        body: "Each language keeps its own decks, stages, Archive, progress stats, and Tutor context. Beginner tracks emphasize recognition and Quick 5m warm-ups; intermediate tracks highlight recall, Context, and Contrast."
                    )
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("How Learning Works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func guideSection(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.bold))
            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 15)
    }
}

struct StateSimulatorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var bindableStore = store

        NavigationStack {
            Form {
                Section {
                    Toggle("AI Unavailable / Over Budget", isOn: $bindableStore.simConfig.aiUnavailable)
                    Toggle("Force Grader/Verifier Disagreement", isOn: $bindableStore.simConfig.forceGraderDisagreement)
                    Toggle("Nothing Due (Empty Queue)", isOn: $bindableStore.simConfig.forceNothingDue)
                    Toggle("Fast Quick Timer (15s instead of 5m)", isOn: $bindableStore.simConfig.fastQuickTimer)
                } header: {
                    Text("Simulate Spec Edge States")
                } footer: {
                    Text("Toggle these to test offline grading fallback, automatic grading reports, empty states, and Quick session expiry.")
                }

                Section("Jump Directly to Exercise Type") {
                    previewButton("Cloze (Sentence Gap)", icon: "rectangle.and.pencil.and.ellipsis", type: .cloze)
                    previewButton("Gap Choice (Next Word)", icon: "text.insert", type: .gapChoice)
                    previewButton("Phrase Cloze", icon: "text.quote", type: .phraseCloze)
                    previewButton("Grammar: Verb Form", icon: "clock.arrow.2.circlepath", type: .verbForm)
                    previewButton("Grammar: Noun Article (der/die/das)", icon: "tag", type: .nounArticle)
                    previewButton("Grammar: Noun Plural", icon: "square.stack.3d.up", type: .nounPlural)
                    previewButton("Grammar: Government", icon: "link", type: .government)
                    previewButton("Recognition (Multiple Choice)", icon: "list.bullet", type: .recognitionTargetToNative)
                    previewButton("Active Recall (Typed)", icon: "brain.head.profile", type: .recall)
                }

                Section("Simulated Notifications") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                                store.showReminderPushBanner = true
                            }
                        }
                    } label: {
                        Label("Trigger \"Review 5 words\" Reminder", systemImage: "bell.badge.fill")
                    }
                }

                Section("Reset") {
                    Button(role: .destructive) {
                        store.resetPrototypeData()
                        dismiss()
                    } label: {
                        Label("Reset All Mock Data", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Prototype Simulator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func previewButton(_ title: String, icon: String, type: ExerciseType) -> some View {
        Button {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                store.startPracticePreviewing(exerciseType: type)
            }
        } label: {
            Label(title, systemImage: icon)
        }
    }
}
