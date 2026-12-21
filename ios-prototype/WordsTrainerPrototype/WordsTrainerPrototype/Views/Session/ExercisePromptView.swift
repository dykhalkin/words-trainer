import SwiftUI

struct ExercisePromptView: View {
    @Environment(AppStore.self) private var store

    let exercise: Exercise
    let session: ActiveSessionState

    @State private var typedAnswer: String = ""
    @State private var pickedArticle: String?
    /// The learner sent a noun without an article: picking one now sends the answer.
    @State private var isWaitingForArticle = false
    @FocusState private var isInputFocused: Bool

    private static let articles = ["der", "die", "das"]

    private var lang: LanguageCode { exercise.answerLanguage }

    var body: some View {
        VStack(spacing: 16) {
            promptCard

            if session.isCheckingAnswer {
                checkingIndicator
            } else if session.gradingFailedAwaitingRetry {
                aiUnavailableFallbackCard
            }

            if exercise.type.isChoice {
                choiceInputSection
            } else {
                typedInputSection
            }
        }
        .onAppear {
            typedAnswer = ""
            if !exercise.type.isChoice {
                isInputFocused = true
            }
        }
    }

    // MARK: - Prompt Card (Tailored per Exercise Type)

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top badge row
            HStack(spacing: 8) {
                Label(exercise.type.rawValue, systemImage: exerciseTypeIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(exerciseTypeTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(exerciseTypeTint.opacity(0.13))
                    .clipShape(Capsule())

                Text(exercise.card.stage.rawValue)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(Capsule())

                Spacer()

                if let meta = exercise.grammarMetaPrimary,
                   exercise.type == .recognitionTargetToNative || exercise.type == .recognitionNativeToTarget {
                    Text(meta)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                } else if session.mode == .quick && !(exercise.card.isDue || exercise.card.stage == .new) {
                    Text("Warm-up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            // Exercise-specific body
            switch exercise.type {
            case .cloze, .phraseCloze:
                clozePromptBody
            case .verbForm:
                verbFormPromptBody
            case .nounArticle:
                nounArticlePromptBody
            case .nounPlural:
                nounPluralPromptBody
            case .government:
                governmentPromptBody
            case .recognitionTargetToNative, .recognitionNativeToTarget:
                recognitionPromptBody
            case .recall:
                recallPromptBody
            }

            if let shape = exercise.shapeHint, !exercise.type.isChoice {
                HStack(spacing: 6) {
                    Image(systemName: "keyboard")
                        .font(.caption2)
                    Text("\(lang.displayName) · \(shape)")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 18)
    }

    // MARK: - Specialized Prompt Layouts

    private var recallPromptBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(exercise.promptTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(exercise.promptMain)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let situation = exercise.situationHint, !situation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                situationBox(situation)
            }
        }
    }

    private var recognitionPromptBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(exercise.promptTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(exercise.promptMain)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
        }
    }

    private var clozePromptBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(exercise.promptTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            // Live inline sentence with styled blank fill
            Text(buildClozeAttributedSentence(template: exercise.promptMain, liveInput: typedAnswer))
                .font(.title3.weight(.semibold))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(exerciseTypeTint.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(exerciseTypeTint.opacity(0.22), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let situation = exercise.situationHint, !situation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                situationBox(situation)
            }
        }
    }

    private var verbFormPromptBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let tense = exercise.grammarMetaPrimary {
                    Text(tense)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.purple)
                        .clipShape(Capsule())
                }
                if let person = exercise.grammarMetaSecondary {
                    Text(person)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.purple.opacity(0.13))
                        .clipShape(Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(exercise.promptMain)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                if let sense = exercise.situationHint {
                    Text(sense)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var nounArticlePromptBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(exercise.promptTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("___")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(exerciseTypeTint)
                Text(exercise.promptMain)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .padding(.vertical, 4)

            if let translation = exercise.situationHint {
                Text(translation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var nounPluralPromptBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(exercise.promptTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text(exercise.promptMain)
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)

                Text(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty ? "die _____" : (typedArticle == nil ? "die " + typedAnswer : typedAnswer))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(exerciseTypeTint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(exerciseTypeTint.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let translation = exercise.situationHint {
                Text(translation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var governmentPromptBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(exercise.promptTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(exercise.promptMain)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)

            if let meta = exercise.grammarMetaSecondary {
                Text(meta)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(exerciseTypeTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(exerciseTypeTint.opacity(0.12))
                    .clipShape(Capsule())
            }

            if let sense = exercise.situationHint {
                Text(sense)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func situationBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "quote.bubble")
                .font(.caption)
                .foregroundStyle(exerciseTypeTint)
                .padding(.top, 2)
            Text("Situation: \(text)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func buildClozeAttributedSentence(template: String, liveInput: String) -> AttributedString {
        let placeholder = liveInput.trimmingCharacters(in: .whitespaces).isEmpty ? " [ _____ ] " : " \(liveInput) "
        let parts = template.components(separatedBy: "___")
        var result = AttributedString()

        for (index, part) in parts.enumerated() {
            var textPart = AttributedString(part)
            textPart.foregroundColor = .primary
            result.append(textPart)

            if index < parts.count - 1 {
                var blankPart = AttributedString(placeholder)
                blankPart.foregroundColor = exerciseTypeTint
                blankPart.font = .title3.weight(.bold)
                blankPart.underlineStyle = .single
                result.append(blankPart)
            }
        }
        return result
    }

    private var exerciseTypeIcon: String {
        switch exercise.type {
        case .recognitionTargetToNative, .recognitionNativeToTarget: return "list.bullet"
        case .recall: return "brain.head.profile"
        case .cloze: return "rectangle.and.pencil.and.ellipsis"
        case .phraseCloze: return "text.quote"
        case .nounArticle: return "tag"
        case .nounPlural: return "square.stack.3d.up"
        case .verbForm: return "clock.arrow.2.circlepath"
        case .government: return "link"
        }
    }

    private var exerciseTypeTint: Color {
        switch exercise.type {
        case .cloze, .phraseCloze: return .indigo
        case .verbForm: return .purple
        case .nounArticle, .nounPlural: return .teal
        case .government: return .blue
        case .recognitionTargetToNative, .recognitionNativeToTarget, .recall: return lang.accentColor
        }
    }

    // MARK: - Choice Inputs (Tailored for Article, Government, and Recognition)

    @ViewBuilder
    private var choiceInputSection: some View {
        switch exercise.type {
        case .nounArticle:
            VStack(spacing: 10) {
                ForEach(exercise.options, id: \.self) { option in
                    let articleWord = option.components(separatedBy: " ").first ?? ""
                    let articleTint = germanArticleTint(articleWord)
                    Button {
                        store.submitAnswer(option)
                    } label: {
                        HStack(spacing: 12) {
                            Text(articleWord)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(articleTint)
                                .frame(width: 48, height: 32)
                                .background(articleTint.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text(option)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isCheckingAnswer)
                }
            }

        case .government:
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(exercise.options, id: \.self) { option in
                    Button {
                        store.submitAnswer(option)
                    } label: {
                        Text(option)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isCheckingAnswer)
                }
            }

        default:
            VStack(spacing: 10) {
                ForEach(exercise.options, id: \.self) { option in
                    Button {
                        store.submitAnswer(option)
                    } label: {
                        HStack {
                            Text(option)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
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
                    .disabled(session.isCheckingAnswer)
                }
            }
        }
    }

    private func germanArticleTint(_ article: String) -> Color {
        switch article.lowercased() {
        case "der": return .blue
        case "die": return .pink
        case "das": return .teal
        default: return lang.accentColor
        }
    }

    // MARK: - Articles

    private var needsArticle: Bool {
        exercise.type == .recall && lang == .de && exercise.card.article != nil && !exercise.card.isPluralRecall
    }

    /// A German plural is always "die", so it is added for the learner.
    private var isPluralAnswer: Bool {
        lang == .de && (exercise.type == .nounPlural
            || (exercise.type == .recall && exercise.card.isPluralRecall))
    }

    /// An article typed by hand always wins over the buttons.
    private var typedArticle: String? {
        let words = typedAnswer.lowercased().split(separator: " ").map(String.init)
        guard words.count > 1, let first = words.first, Self.articles.contains(first) else { return nil }
        return first
    }

    private func submitTyped() {
        let text = typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if typedArticle != nil || !(needsArticle || isPluralAnswer) {
            store.submitAnswer(text)
        } else if isPluralAnswer {
            store.submitAnswer("die " + text)
        } else if let pickedArticle {
            store.submitAnswer(pickedArticle + " " + text)
        } else {
            isWaitingForArticle = true
            Haptics.warning()
        }
    }

    private var articlePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(Self.articles, id: \.self) { article in
                    let isPicked = (typedArticle ?? pickedArticle) == article
                    let tint = germanArticleTint(article)
                    Button {
                        pickedArticle = article
                        Haptics.light()
                        if isWaitingForArticle {
                            isWaitingForArticle = false
                            submitTyped()
                        }
                    } label: {
                        Text(article)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(isPicked ? Color.white : tint)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isPicked ? tint : tint.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isCheckingAnswer || typedArticle != nil)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            if isWaitingForArticle {
                Text("Pick the article to send your answer")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Typed Input

    private var typedInputSection: some View {
        VStack(spacing: 12) {
            if needsArticle {
                articlePicker
            }

            HStack(spacing: 10) {
                if isPluralAnswer && typedArticle == nil {
                    Text("die")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                TextField(typedPlaceholder, text: $typedAnswer)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isInputFocused)
                    .submitLabel(.send)
                    .onSubmit(submitTyped)
                    .onChange(of: typedAnswer) { isWaitingForArticle = false }

                Button(action: submitTyped) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary.opacity(0.4) : exerciseTypeTint)
                }
                .disabled(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                store.skipCurrentExercise()
            } label: {
                Text("Show answer and skip")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
            .disabled(session.isCheckingAnswer)
        }
    }

    private var typedPlaceholder: String {
        switch exercise.type {
        case .cloze, .phraseCloze: return "Fill the blank in \(lang.displayName)…"
        case .verbForm: return "Type verb form…"
        case .nounPlural: return "Type the plural…"
        case .recall where needsArticle: return "Type the noun…"
        default: return "Type in \(lang.displayName)…"
        }
    }

    // MARK: - Async Checking & AI Unavailable States

    private var checkingIndicator: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(exerciseTypeTint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Checking…")
                    .font(.subheadline.weight(.semibold))
                Text(session.duplicateSubmitNotice ?? "Grader + independent verifier reviewing your answer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .surfaceCard(padding: 14)
    }

    private var aiUnavailableFallbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
                Text("AI grading unavailable")
                    .font(.subheadline.weight(.semibold))
            }
            Text("Your answer «\(session.pendingFailedAnswer)» couldn't be checked right now. This is not counted as an error—your exercise stays open.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button("Check again") {
                    store.retryFailedGrading()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(exerciseTypeTint)
                .foregroundStyle(.white)
                .clipShape(Capsule())

                Button("Continue ungraded") {
                    store.continueWithoutGradeAfterFailure()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.tertiarySystemGroupedBackground))
                .foregroundStyle(.primary)
                .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 14)
    }
}
