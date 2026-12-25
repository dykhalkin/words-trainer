import SwiftUI

struct ContrastSessionView: View {
    @Environment(AppStore.self) private var store
    let session: ActiveSessionState

    var body: some View {
        ScrollView {
            if let script = session.contrastScript {
                VStack(spacing: 16) {
                    if session.contrastShowingLesson {
                        lessonView(lesson: script.lesson)
                    } else if session.contrastIndex < script.questions.count {
                        questionView(
                            lesson: script.lesson,
                            question: script.questions[session.contrastIndex],
                            index: session.contrastIndex,
                            total: script.questions.count
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
        }
    }

    private func lessonView(lesson: ContrastLesson) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Contrast Mini-Lesson")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                    .textCase(.uppercase)
                Text("\(lesson.firstExpression)  vs  \(lesson.secondExpression)")
                    .font(.title2.weight(.bold))
                Text("Separate practice · 3 exercises · does not change review intervals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                expressionLessonBox(
                    title: lesson.firstExpression,
                    summary: lesson.firstSummary,
                    example: lesson.firstExample,
                    tint: session.language.accentColor
                )
                expressionLessonBox(
                    title: lesson.secondExpression,
                    summary: lesson.secondSummary,
                    example: lesson.secondExample,
                    tint: .teal
                )
            }

            Button {
                store.beginContrastQuestions()
            } label: {
                HStack {
                    Text("Start 3 Exercises")
                        .font(.headline)
                    Image(systemName: "arrow.right")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.teal)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func expressionLessonBox(title: String, summary: String, example: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(tint)
            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Text(example)
                .font(.subheadline)
                .italic()
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 16)
    }

    private func questionView(lesson: ContrastLesson, question: ContrastQuestion, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Stepper dots
            HStack(spacing: 6) {
                ForEach(0..<total, id: \.self) { step in
                    Capsule()
                        .fill(step <= index ? Color.teal : Color.secondary.opacity(0.25))
                        .frame(height: 5)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Focus: \(question.focusDimension)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.teal.opacity(0.12))
                    .clipShape(Capsule())

                Text(question.situation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text(question.sentenceWithGap)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 18)

            if let picked = session.contrastSelectedChoice {
                let isRight = picked == question.correctChoice
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: isRight ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(isRight ? .green : .red)
                        Text(isRight ? "Correct" : "Best fit: \(choiceLabel(question.correctChoice, lesson: lesson))")
                            .font(.headline)
                            .foregroundStyle(isRight ? .green : .red)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("• \(lesson.firstExpression): \(question.firstReason)")
                        Text("• \(lesson.secondExpression): \(question.secondReason)")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(question.fullExamples, id: \.self) { ex in
                            Text(ex)
                                .font(.subheadline)
                                .italic()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(padding: 16)

                Button {
                    store.nextContrastQuestion()
                } label: {
                    Text(index + 1 < total ? "Next Exercise" : "Finish Contrast")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.teal)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 10) {
                    ForEach(ContrastChoice.allCases) { choice in
                        Button {
                            store.selectContrastChoice(choice)
                        } label: {
                            HStack {
                                Text(choiceLabel(choice, lesson: lesson))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 15)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func choiceLabel(_ choice: ContrastChoice, lesson: ContrastLesson) -> String {
        switch choice {
        case .onlyFirst: return "Only «\(lesson.firstExpression)»"
        case .onlySecond: return "Only «\(lesson.secondExpression)»"
        case .bothFit: return "Both fit"
        }
    }
}

struct ContextSessionView: View {
    @Environment(AppStore.self) private var store
    let session: ActiveSessionState

    @State private var responseText: String = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let unavailable = session.contextUnavailableMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text("Context Practice Unavailable")
                            .font(.headline)
                        Text(unavailable)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Close") {
                            store.stopCurrentSession()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .surfaceCard(padding: 24)
                } else if session.isGeneratingContext {
                    VStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.2)
                        Text("Creating a new context…")
                            .font(.headline)
                        Text("Writing a fresh \(session.language.displayName) situation with zero stakes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .surfaceCard(padding: 28)
                } else if let result = session.currentContextResult {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Image(systemName: result.isAccepted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(result.isAccepted ? .green : .orange)
                            Text(result.isAccepted ? "Natural reply" : "Needs a bit more")
                                .font(.headline)
                                .foregroundStyle(result.isAccepted ? .green : .orange)
                            Spacer()
                            Text("Zero stakes")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        Text(result.learnerAnswer)
                            .font(.body.weight(.medium))

                        Text(result.feedback)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Divider()

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Reference phrasing")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            Text(result.exercise.referenceAnswer)
                                .font(.subheadline)
                                .italic()
                            Text(result.exercise.naturalNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard(padding: 18)

                    Button {
                        responseText = ""
                        store.requestNextContextExercise()
                    } label: {
                        Text("Next Situation")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.indigo)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else if let ex = session.currentContextExercise {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(ex.settingTag)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.indigo)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.indigo.opacity(0.12))
                                .clipShape(Capsule())
                            Spacer()
                            Text("No schedule impact")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(ex.situation)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Text(ex.task)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard(padding: 18)

                    VStack(spacing: 10) {
                        AnswerField(
                            placeholder: "Reply in \(session.language.displayName)…", language: session.language,
                            text: $responseText, minLines: 3
                        )
                            .padding(14)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        MissingKeyboardTip(language: session.language)

                        Button {
                            store.submitContextAnswer(responseText)
                        } label: {
                            HStack {
                                if session.isCheckingAnswer {
                                    ProgressView().tint(.white)
                                }
                                Text(session.isCheckingAnswer ? "Checking…" : "Submit Reply")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(responseText.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary.opacity(0.3) : Color.indigo)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .disabled(responseText.trimmingCharacters(in: .whitespaces).isEmpty || session.isCheckingAnswer)
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
    }
}

struct SessionSummaryView: View {
    let summary: SessionSummary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()

                Image(systemName: summary.assessedCount > 0 ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 56))
                    .foregroundStyle(summary.language.accentColor)

                VStack(spacing: 6) {
                    LanguageBadge(language: summary.language, showLevel: true)
                    Text("\(summary.mode.rawValue) Summary")
                        .font(.title2.weight(.bold))
                    if let message = summary.closingMessage {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

                HStack(spacing: 24) {
                    VStack(spacing: 4) {
                        Text("\(summary.correctCount) / \(summary.assessedCount)")
                            .font(.title.weight(.bold).monospacedDigit())
                        Text("Correct / Assessed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if summary.completedCount != summary.assessedCount {
                        Divider().frame(height: 36)
                        VStack(spacing: 4) {
                            Text("\(summary.completedCount)")
                                .font(.title.weight(.bold).monospacedDigit())
                            Text("Completed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .surfaceCard(padding: 20)

                if !summary.mode.affectsSchedule {
                    Text("Practice mode — intervals and review statistics were unchanged.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("Back to Train")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(summary.language.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(Color(.systemGroupedBackground))
        }
        .presentationDetents([.medium])
    }
}
