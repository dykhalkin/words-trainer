import SwiftUI

/// One Lock Screen question opened in the app.
struct QuizSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State var question: QuizQuestion
    @State private var picked: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(question.ask).font(.subheadline).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(question.prompt).font(question.type == "gap_choice" ? .title3.bold() : .title.bold())
                        if let hint = question.hint { Text(hint).foregroundStyle(.secondary) }
                    }
                    ForEach(question.options, id: \.self) { option in
                        Button { pick(option) } label: { optionLabel(option) }
                            .buttonStyle(.plain)
                            .disabled(picked != nil)
                    }
                    if let picked {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(picked == question.answer ? "Correct" : "Not quite").font(.headline)
                            if let note = question.notes?[picked] { Text(note) }
                            Text(question.solution)
                            if !question.example.isEmpty { Text(question.example).foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                if picked != nil {
                    Button { next() } label: { Text("One more").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Quick question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private func optionLabel(_ option: String) -> some View {
        let isAnswer = picked != nil && option == question.answer
        let isMistake = picked == option && option != question.answer
        return HStack {
            Text(option)
            Spacer()
            if isAnswer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            if isMistake { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .contentShape(.rect)
    }

    private func pick(_ option: String) {
        picked = option
        if store.answerQuiz(question, option: option) { Haptics.success() } else { Haptics.error() }
    }

    private func next() {
        guard let new = store.nextQuizQuestion(excluding: question) else { return dismiss() }
        question = new
        picked = nil
    }
}
