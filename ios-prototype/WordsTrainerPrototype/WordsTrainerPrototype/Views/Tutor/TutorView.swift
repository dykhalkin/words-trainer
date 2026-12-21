import SwiftUI

struct TutorView: View {
    @Environment(AppStore.self) private var store

    var overrideLanguage: LanguageCode? = nil
    var embeddedInSheet: Bool = false

    @State private var draftText: String = ""
    @FocusState private var isComposerFocused: Bool

    private var lang: LanguageCode { overrideLanguage ?? store.activeLanguage }
    private var messages: [TutorMessage] { store.tutorThreads[lang] ?? [] }
    private var isReplying: Bool { store.tutorReplyingLanguages.contains(lang) }
    private var canSend: Bool {
        !isReplying && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static let typingRowId = "tutor-typing"

    var body: some View {
        Group {
            if embeddedInSheet {
                threadContent
            } else {
                NavigationStack {
                    threadContent
                        .navigationTitle("Tutor")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Menu {
                                    ForEach(LanguageCode.allCases) { option in
                                        Button {
                                            store.switchLanguage(to: option)
                                        } label: {
                                            Label("\(option.flag) \(option.displayName) · \(option.cefrLevel.rawValue)", systemImage: option == lang ? "checkmark" : "")
                                        }
                                    }
                                } label: {
                                    LanguageBadge(language: lang, showLevel: true)
                                }
                            }
                        }
                }
            }
        }
    }

    private var threadContent: some View {
        VStack(spacing: 0) {
            if store.isTutorUnavailable {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .foregroundStyle(.orange)
                    Text("Tutor unavailable (AI offline / budget reached). Core Practice still works.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.12))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }
                        if isReplying {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Tutor is thinking…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .id(Self.typingRowId)
                        } else if messages.isEmpty {
                            ContentUnavailableView(
                                "Ask your \(lang.displayName) tutor",
                                systemImage: "bubble.left.and.text.bubble.right",
                                description: Text("Ask about grammar or a word, or request a new card for your deck.")
                            )
                            .padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .background(Color(.systemGroupedBackground))
                // The keyboard covers the tab bar, so it must always be easy to close.
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(TapGesture().onEnded { isComposerFocused = false })
                .onAppear {
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .onChange(of: isReplying) { _, replying in
                    if replying {
                        withAnimation { proxy.scrollTo(Self.typingRowId, anchor: .bottom) }
                    }
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            // Quick prompts strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickPromptChip("Propose a useful \(lang.cefrLevel.rawValue) card")
                    quickPromptChip("What are my due cards?")
                    quickPromptChip("Explain a grammar nuance")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(Color(.systemBackground))

            // Composer
            HStack(spacing: 10) {
                TextField("Ask \(lang.displayName) Tutor…", text: $draftText)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .focused($isComposerFocused)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)

                if isComposerFocused {
                    Button {
                        isComposerFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Hide keyboard")
                }

                Button(action: sendDraft) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(canSend ? lang.accentColor : Color.secondary.opacity(0.4))
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))
        }
    }

    private func sendDraft() {
        guard canSend else { return }
        let text = draftText
        draftText = ""
        isComposerFocused = false
        store.sendTutorMessage(text, in: lang)
    }

    private func quickPromptChip(_ text: String) -> some View {
        Button {
            isComposerFocused = false
            store.sendTutorMessage(text, in: lang)
        } label: {
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isReplying)
    }

    /// Inline emphasis only; line breaks are kept and the text is never treated as a format string.
    private func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    @ViewBuilder
    private func messageRow(_ message: TutorMessage) -> some View {
        VStack(alignment: message.isLearner ? .trailing : .leading, spacing: 8) {
            if let tag = message.contextTag {
                Text(tag)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(lang.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(lang.accentColor.opacity(0.12))
                    .clipShape(Capsule())
            }

            HStack {
                if message.isLearner { Spacer(minLength: 48) }
                Text(formatted(message.text))
                    .font(.subheadline)
                    .foregroundStyle(message.isLearner ? Color.white : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(message.isLearner ? lang.accentColor : Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                if !message.isLearner { Spacer(minLength: 32) }
            }

            if let proposal = message.proposal {
                CardProposalPreviewCard(
                    messageId: message.id,
                    threadLanguage: lang,
                    proposal: proposal
                )
            }
        }
    }
}

struct CardProposalPreviewCard: View {
    @Environment(AppStore.self) private var store

    let messageId: UUID
    let threadLanguage: LanguageCode
    let proposal: CardProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Deck: \(proposal.targetDeckName)", systemImage: "rectangle.stack.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(proposal.language.accentColor)
                Spacer()
                Text("\(proposal.items.count) card\(proposal.items.count == 1 ? "" : "s")")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(proposal.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.dictionaryForm)
                            .font(.subheadline.weight(.bold))
                        Text(item.kind.displayLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(Capsule())
                        Spacer()
                    }

                    Text("\(item.translation) — \(item.sense)")
                        .font(.caption)
                        .foregroundStyle(.primary)

                    Text("Context: \(item.usageContext)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let gov = item.government {
                        Text("Government: \(gov)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(proposal.language.accentColor)
                    }

                    if let warning = item.warning {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                            Text(warning)
                                .font(.caption2)
                        }
                        .foregroundStyle(.orange)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if proposal.resolution == .pending {
                HStack(spacing: 10) {
                    Button {
                        store.resolveProposal(messageId: messageId, language: threadLanguage, approve: true)
                    } label: {
                        Text("Add")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(proposal.language.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.resolveProposal(messageId: messageId, language: threadLanguage, approve: false)
                    } label: {
                        Text("Reject")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .foregroundStyle(.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .disabled(proposal.isResolving)
                .opacity(proposal.isResolving ? 0.5 : 1)
            } else if let outcome = proposal.outcomeSummary {
                HStack(spacing: 6) {
                    Image(systemName: proposal.resolution == .added ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(proposal.resolution == .added ? .green : .secondary)
                    Text(outcome)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .surfaceCard(padding: 14)
    }
}

struct TutorExplainSheet: View {
    let result: ExerciseResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TutorView(overrideLanguage: result.exercise.card.language, embeddedInSheet: true)
                .navigationTitle("Explain · \(result.exercise.card.visibleForm)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
