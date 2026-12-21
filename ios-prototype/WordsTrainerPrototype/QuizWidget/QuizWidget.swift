import SwiftUI
import WidgetKit

struct QuizEntry: TimelineEntry {
    let date: Date
    let question: QuizQuestion?
}

struct QuizProvider: TimelineProvider {
    private static let step: TimeInterval = 20 * 60

    func placeholder(in context: Context) -> QuizEntry {
        QuizEntry(date: .now, question: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuizEntry) -> Void) {
        completion(QuizEntry(date: .now, question: SharedQuizStore.load().first ?? Self.sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuizEntry>) -> Void) {
        let questions = SharedQuizStore.load()
        guard !questions.isEmpty else {
            completion(Timeline(entries: [QuizEntry(date: .now, question: nil)], policy: .after(.now + 3600)))
            return
        }
        let slot = Int(Date.now.timeIntervalSince1970 / Self.step)
        let entries = (0..<36).map { offset in
            QuizEntry(
                date: offset == 0 ? .now : Date(timeIntervalSince1970: Double(slot + offset) * Self.step),
                question: questions[(slot + offset) % questions.count]
            )
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private static let sample = QuizQuestion(
        id: "sample", cardId: UUID(), type: "noun_article", ask: "der, die or das?", prompt: "Vertrag",
        hint: "договор", options: ["der", "die", "das"], answer: "der", solution: "", example: ""
    )
}

struct QuizWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: QuizEntry

    var body: some View {
        Group {
            if let question = entry.question {
                switch family {
                case .accessoryInline:
                    Text("\(question.prompt): \(question.ask)")
                case .systemSmall:
                    VStack(alignment: .leading, spacing: 6) {
                        Text(question.ask).font(.caption).foregroundStyle(.secondary)
                        Text(question.prompt).font(.title3.bold()).minimumScaleFactor(0.6).lineLimit(3)
                        if let hint = question.hint {
                            Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Text("Tap to answer").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                default:
                    VStack(alignment: .leading, spacing: 1) {
                        Text(question.ask).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                        Text(question.prompt)
                            .font(.headline)
                            .minimumScaleFactor(0.65)
                            .lineLimit(question.hint == nil ? 2 : 1)
                            .widgetAccentable()
                        if let hint = question.hint {
                            Text(hint).font(.caption2).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Open AiLang to load your words").font(.caption)
            }
        }
        .containerBackground(.background, for: .widget)
        .widgetURL(entry.question?.url)
    }
}

@main
struct QuizWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuizWidget", provider: QuizProvider()) { QuizWidgetView(entry: $0) }
            .configurationDisplayName("Word quiz")
            .description("A question from your words. Tap it to answer.")
            .supportedFamilies([.accessoryRectangular, .accessoryInline, .systemSmall])
    }
}
