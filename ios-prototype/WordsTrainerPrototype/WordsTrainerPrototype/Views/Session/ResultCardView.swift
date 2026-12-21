import SwiftUI

struct ResultCardView: View {
    @Environment(AppStore.self) private var store

    let result: ExerciseResult
    let language: LanguageCode

    @State private var showArchiveConfirm = false

    private var card: Card { result.exercise.card }

    var body: some View {
        VStack(spacing: 14) {
            // Main Structured Result Card (Spec 7.5)
            VStack(alignment: .leading, spacing: 14) {
                // 1. Status Header
                HStack(spacing: 8) {
                    Image(systemName: result.status.systemImage)
                        .font(.title3)
                        .foregroundStyle(result.status.color)
                    Text(result.status.rawValue)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(result.status.color)
                    Spacer()
                    if result.gradedLocally {
                        Text("Instant")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(Capsule())
                    }
                }

                // 2. Answer Block
                answerBlock

                // 3. Translation & Pronunciation
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.translation)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if !card.pronunciation.isEmpty {
                        Text(card.pronunciation)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                // 4. Explanation
                if let explanation = result.explanation, !explanation.isEmpty {
                    Text(explanation)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 5. Schedule Note (mandatory for Fits, helpful everywhere)
                if let note = result.scheduleNote, !note.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: result.status == .fits ? "calendar.badge.clock" : "info.circle")
                            .font(.caption)
                            .foregroundStyle(result.status == .fits ? .teal : .secondary)
                            .padding(.top, 2)
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // 6. Government
                if let gov = card.government, !gov.isEmpty {
                    HStack(spacing: 6) {
                        Text("Government")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(gov)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(language.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(language.accentColor.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }

                // 7. Passive Verb 3-Tense Strip
                if let strip = card.verbStrip {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("3rd person singular · passive exposure")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(strip.formatted)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // 8. Example Sentence
                if card.example != result.correctedAnswer {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Example")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(card.example)
                            .font(.subheadline)
                            .italic()
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 18)

            // Action Strip under every result (Spec 7.5)
            actionStrip

            // Primary Next / Contrast CTAs
            continuationControls
        }
        .alert("Archive «\(card.visibleForm)»?", isPresented: $showArchiveConfirm) {
            Button("Archive", role: .destructive) {
                store.archiveCard(card.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Moves this card to \(language.displayName) Archive and removes it from training. Review history and progress stay preserved.")
        }
    }

    @ViewBuilder
    private var answerBlock: some View {
        switch result.status {
        case .correct:
            Text(result.correctedAnswer)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)

        case .fits:
            VStack(alignment: .leading, spacing: 4) {
                Text(result.learnerAnswer)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.teal)
                Text("Also: «\(card.visibleForm)»")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

        case .almostCorrect:
            HStack(spacing: 8) {
                Text(result.learnerAnswer)
                    .font(.title3)
                    .strikethrough(true, color: .secondary)
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(DiffTextBuilder.highlightedCorrection(learner: result.learnerAnswer, target: result.correctedAnswer))
            }

        case .notQuite:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(result.learnerAnswer)
                        .font(.body)
                        .strikethrough(true, color: .red.opacity(0.7))
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(result.correctedAnswer)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                }
            }

        case .skipped:
            Text(result.correctedAnswer)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)

        case .ungraded:
            VStack(alignment: .leading, spacing: 4) {
                Text("Your answer: \(result.learnerAnswer)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
    }

    private var actionStrip: some View {
        HStack(spacing: 8) {
            resultActionButton(title: "Real speech", icon: "waveform") {
                store.speechSheetQuery = (word: card.cleanSpeechQuery, language: language)
            }
            resultActionButton(title: "Explain", icon: "bubble.left.and.text.bubble.right") {
                store.openExplainSheet(for: result)
            }
            resultActionButton(title: "Report", icon: "flag") {
                store.reportSheetExercise = result
            }
            resultActionButton(title: "Archive", icon: "archivebox") {
                showArchiveConfirm = true
            }
        }
    }

    private func resultActionButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.medium))
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var continuationControls: some View {
        VStack(spacing: 10) {
            if result.status == .fits, let contrast = result.contrastScript {
                Button {
                    store.startContrast(script: contrast)
                } label: {
                    HStack {
                        Image(systemName: "arrow.left.arrow.right")
                        Text("Differences · 3 exercises")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.teal)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Button {
                store.advanceToNextExercise()
            } label: {
                HStack {
                    Text(result.status.requiresExplicitNext ? "Next" : "Next Exercise")
                        .font(.headline)
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(result.status == .fits ? Color(.secondarySystemGroupedBackground) : language.accentColor)
                .foregroundStyle(result.status == .fits ? Color.primary : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
