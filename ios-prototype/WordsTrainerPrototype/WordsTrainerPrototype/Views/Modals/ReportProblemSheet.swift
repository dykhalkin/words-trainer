import SwiftUI

struct ReportProblemSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let result: ExerciseResult

    @State private var createdReport: ProblemReport?
    @State private var commentText: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let report = createdReport {
                    commentStepView(report: report)
                } else {
                    categoryStepView
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Report a Problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(createdReport == nil ? "Cancel" : "Skip comment") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var categoryStepView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Card: \(result.exercise.card.visibleForm)")
                    .font(.headline)
                Text("Choose what went wrong. The report is saved immediately with a snapshot of this exercise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                ForEach(ReportCategory.learnerChoices) { category in
                    Button {
                        createdReport = store.createReport(for: result, category: category)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(category.rawValue)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(category.removesCardFromTraining
                                     ? "Removes this card from all training until fixed."
                                     : "Keeps this card in training.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .surfaceCard(padding: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func commentStepView(report: ProblemReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Report saved (\(report.category.rawValue))")
                        .font(.subheadline.weight(.semibold))
                    Text(report.removedFromTraining
                         ? "This card has been paused from training until reviewed."
                         : "This card remains active in your training queue.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 14)

            VStack(alignment: .leading, spacing: 8) {
                Text("Optional comment (3–2000 characters)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $commentText)
                    .frame(height: 110)
                    .padding(8)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Text("Skip & Resume")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    store.attachComment(commentText, to: report.id)
                    dismiss()
                } label: {
                    Text("Save Comment")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(commentText.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 ? Color.accentColor : Color.secondary.opacity(0.3))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(commentText.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                .buttonStyle(.plain)
            }
        }
    }
}

struct OpenReportsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.reports.isEmpty {
                    ContentUnavailableView("No Open Reports", systemImage: "checkmark.shield", description: Text("Any card, question, or automatic grading reports will appear here."))
                } else {
                    ForEach(store.reports) { report in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(report.cardForm)
                                    .font(.headline)
                                Spacer()
                                LanguageBadge(language: report.language, showLevel: false)
                            }
                            HStack(spacing: 8) {
                                Text(report.category.shortBadge)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.14))
                                    .clipShape(Capsule())
                                if report.removedFromTraining {
                                    Text("Paused from training")
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                            if let comment = report.comment {
                                Text(comment)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Open Reports")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
