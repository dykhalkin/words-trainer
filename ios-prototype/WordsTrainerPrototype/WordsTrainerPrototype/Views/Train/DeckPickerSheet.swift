import SwiftUI

struct DeckPickerSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var lang: LanguageCode { store.activeLanguage }

    var body: some View {
        NavigationStack {
            List {
                Section("Training Scope · \(lang.flag) \(lang.displayName)") {
                    Button {
                        store.selectedDeckId = nil
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("All active decks")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("\(store.cards(for: lang).count) active · \(store.dueCount(for: lang)) due")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.selectedDeckId == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(lang.accentColor)
                            }
                        }
                    }

                    ForEach(store.activeDecks(for: lang)) { deck in
                        Button {
                            store.selectedDeckId = deck.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(deck.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("\(store.cards(for: lang, deckId: deck.id).count) active · \(store.dueCount(for: lang, deckId: deck.id)) due · \(store.newCount(for: lang, deckId: deck.id)) new")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.selectedDeckId == deck.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(lang.accentColor)
                                }
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        Label("Archive", systemImage: "archivebox")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(store.archivedCount(for: lang)) cards")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Archive is reserved per language and excluded from training. Progress and history stay preserved. Creating or renaming decks is an admin action.")
                }
            }
            .navigationTitle("Choose Deck")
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

struct ContrastPairPickerSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var firstWord: String = ""
    @State private var secondWord: String = ""

    private var lang: LanguageCode { store.activeLanguage }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("First expression (active card)", text: $firstWord)
                        .autocorrectionDisabled()
                    TextField("Second expression (any close word)", text: $secondWord)
                        .autocorrectionDisabled()
                } header: {
                    Text("Compare two \(lang.displayName) expressions")
                } footer: {
                    Text("Runs 3 focused exercises with an opening mini-lesson. Does not affect review schedules.")
                }

                Section("Suggested pair for \(lang.flag) \(lang.displayName)") {
                    Button {
                        let pair = suggestedPair
                        firstWord = pair.0
                        secondWord = pair.1
                    } label: {
                        HStack {
                            Text("\(suggestedPair.0)  vs  \(suggestedPair.1)")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text("Fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(lang.accentColor)
                        }
                    }
                }
            }
            .navigationTitle("Contrast Practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        dismiss()
                        store.startManualContrast(firstWord: firstWord, secondWord: secondWord)
                    }
                    .disabled(firstWord.trimmingCharacters(in: .whitespaces).isEmpty || secondWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                let pair = suggestedPair
                firstWord = pair.0
                secondWord = pair.1
            }
        }
        .presentationDetents([.medium])
    }

    private var suggestedPair: (String, String) {
        switch lang {
        case .de: return ("zugänglich", "verfügbar")
        case .en: return ("mitigate", "reduce")
        case .es: return ("entender", "comprender")
        }
    }
}
