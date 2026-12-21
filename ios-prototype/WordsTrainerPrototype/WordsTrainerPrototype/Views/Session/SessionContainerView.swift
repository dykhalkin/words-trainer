import SwiftUI

struct SessionContainerView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        if let session = store.activeSession {
            NavigationStack {
                ZStack {
                    Color(.systemGroupedBackground).ignoresSafeArea()

                    switch session.mode {
                    case .contrast:
                        ContrastSessionView(session: session)
                    case .context:
                        ContextSessionView(session: session)
                    case .practice, .reminder, .quick:
                        standardDrillBody(session: session)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        sessionStatusPill(session: session)
                    }
                    ToolbarItem(placement: .principal) {
                        LanguageBadge(language: session.language, showLevel: true)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Stop") {
                            store.stopCurrentSession()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                }
                .sheet(item: Binding(
                    get: { store.explainSheetResult },
                    set: { store.explainSheetResult = $0 }
                )) { result in
                    TutorExplainSheet(result: result)
                }
                .sheet(item: Binding(
                    get: { store.reportSheetExercise },
                    set: { store.reportSheetExercise = $0 }
                )) { result in
                    ReportProblemSheet(result: result)
                }
                .sheet(isPresented: Binding(
                    get: { store.speechSheetQuery != nil },
                    set: { if !$0 { store.speechSheetQuery = nil } }
                )) {
                    if let query = store.speechSheetQuery {
                        RealSpeechPreviewSheet(word: query.word, language: query.language)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func standardDrillBody(session: ActiveSessionState) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if let result = session.currentResult {
                    ResultCardView(result: result, language: session.language)
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else if let exercise = session.currentExercise {
                    ExercisePromptView(
                        exercise: exercise,
                        session: session
                    )
                    .id(exercise.id)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .animation(.snappy(duration: 0.25), value: session.currentResult?.id)
        }
    }

    @ViewBuilder
    private func sessionStatusPill(session: ActiveSessionState) -> some View {
        switch session.mode {
        case .quick:
            let mins = session.quickRemainingSeconds / 60
            let secs = session.quickRemainingSeconds % 60
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.caption.weight(.semibold))
                Text(String(format: "%d:%02d", mins, secs))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(session.quickRemainingSeconds <= 20 ? Color.red : session.language.accentColor)
        case .reminder:
            Text("\(min(5, session.exercisesIssuedCount)) / 5")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(session.language.accentColor)
        case .contrast:
            let total = session.contrastScript?.questions.count ?? 3
            Text(session.contrastShowingLesson ? "Lesson" : "\(session.contrastIndex + 1) / \(total)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.teal)
        case .context:
            Text("Context")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
        case .practice:
            Text(session.completedCount == 0 ? "Practice" : "\(session.correctCount)/\(session.assessedCount)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

struct RealSpeechPreviewSheet: View {
    let word: String
    let language: LanguageCode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(language.accentColor)

                VStack(spacing: 6) {
                    Text("Hear in Real Speech")
                        .font(.title3.weight(.bold))
                    Text("Clean lexical query: «\(word)»")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("Opens real native-speaker clips in \(language.displayName)", systemImage: "play.rectangle")
                    Label("Case labels, ellipses & helper tags are stripped automatically", systemImage: "checkmark.seal")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(padding: 14)

                if let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                   let url = URL(string: String(format: language.realSpeechBaseURL, encoded)) {
                    Link(destination: url) {
                        Label("Open on YouGlish", systemImage: "safari")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(language.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                Spacer()
            }
            .padding(20)
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
