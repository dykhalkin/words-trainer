import Foundation

struct QuizSettings: Codable, Equatable {
    var isOn = false
    var perDay = 5
    var days = Set(Weekday.allCases)
    var startHour = 9
    var endHour = 21

    private static let key = "words_trainer.quiz_settings.v1"

    static func load() -> QuizSettings {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(QuizSettings.self, from: $0) } ?? QuizSettings()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

/// What the quiz asked lately, so words do not repeat too soon and missed ones come back.
struct QuizMemory: Codable {
    var asked: [UUID: Date] = [:]
    var missed: [UUID: Date] = [:]
    var answeredQuestionIds: [String] = []

    private static let key = "words_trainer.quiz_memory.v1"

    static func load() -> QuizMemory {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(QuizMemory.self, from: $0) } ?? QuizMemory()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// False when this question was already answered, for example in the app and then in a notification.
    mutating func record(_ question: QuizQuestion, correct: Bool, now: Date = .now) -> Bool {
        guard !answeredQuestionIds.contains(question.id) else { return false }
        answeredQuestionIds = (answeredQuestionIds + [question.id]).suffix(100)
        asked = asked.filter { now.timeIntervalSince($0.value) < 2 * 86_400 }
        asked[question.cardId] = now
        missed[question.cardId] = correct ? nil : now
        return true
    }
}

enum QuizPlanner {
    static let daysAhead = 7
    static let repeatAfter: TimeInterval = 20 * 3600
    static let retryAfter: TimeInterval = 3600

    // MARK: When

    /// Times for the coming week. After three days without opening the app or answering there are
    /// fewer each day, and after a week none: both rebuild this plan.
    static func slots(_ settings: QuizSettings, now: Date = .now, calendar: Calendar = .current) -> [Date] {
        guard settings.isOn else { return [] }
        let hours = settings.endHour > settings.startHour
            ? settings.endHour - settings.startHour
            : settings.endHour - settings.startHour + 24
        let today = calendar.startOfDay(for: now)
        // Yesterday's window may run past midnight.
        return (-1..<daysAhead).flatMap { offset -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let start = calendar.date(bySettingHour: settings.startHour, minute: 0, second: 0, of: day),
                  let weekday = Weekday(rawValue: (calendar.component(.weekday, from: day) + 5) % 7 + 1),
                  settings.days.contains(weekday) else { return [] }
            let count = offset < 3 ? settings.perDay : offset < 5 ? (settings.perDay + 1) / 2 : 1
            let gap = Double(hours) * 60 / Double(count)
            return (0..<count).map { index in
                // Shifted a little from day to day; the same whenever the plan is rebuilt.
                let dayNumber = calendar.component(.day, from: day)
                let shift = Double((dayNumber * 7 + index * 5) % 11 - 5) / 10 * gap * 0.5
                let minutes = ((Double(index) + 0.5) * gap + shift) / 5
                return start.addingTimeInterval(minutes.rounded() * 300)
            }
        }
        .filter { $0 > now.addingTimeInterval(60) }
        .sorted()
    }

    // MARK: What

    /// One question for each date: missed words first, then due and difficult ones. The widget is
    /// too small for `sentences`.
    static func questions(
        for dates: [Date], cards: [Card], memory: QuizMemory, sentences: Bool = true
    ) -> [QuizQuestion?] {
        let active = cards.filter { $0.status == .active }
        let studied = active.filter { $0.stage != .new }
        let pool = (studied.isEmpty ? active : studied)
            .map { (card: $0, rank: rank($0) + Double.random(in: 0..<1)) }
            .sorted { $0.rank > $1.rank }
            .map(\.card)
        let options = ChoiceOptions.Pool(active)
        var last = memory.asked
        var missed = memory.missed
        return dates.map { date in
            func rested(_ card: Card) -> Bool {
                last[card.id].map { date.timeIntervalSince($0) >= repeatAfter } ?? true
            }
            let retry = pool.first { card in missed[card.id].map { date.timeIntervalSince($0) >= retryAfter } ?? false }
            let unused = pool.first { last[$0.id] == nil }
            let ordered = [retry, unused].compactMap { $0 }
                + pool.filter(rested).sorted { last[$0.id] ?? .distantPast < last[$1.id] ?? .distantPast }
            for card in ordered {
                if let question = question(for: card, among: options, sentences: sentences) {
                    last[card.id] = date
                    missed[card.id] = nil
                    return question
                }
            }
            return nil
        }
    }

    private static func rank(_ card: Card) -> Double {
        (card.stage == .relearning ? 4 : 0) + (card.isDue ? 3 : 0) + min(3, Double(card.lapses) * 0.75)
    }

    static func question(for card: Card, among others: ChoiceOptions.Pool, sentences: Bool) -> QuizQuestion? {
        let meaning = short(card.translation)
        if card.kind == .noun, !card.isPluralRecall, let article = card.article, let noun = card.singularBare,
           ["der", "die", "das"].contains(article), Bool.random() {
            return make(card, "noun_article", "der, die or das?", noun, meaning, ["der", "die", "das"], article)
        }
        if sentences, let gap = card.choices?.gaps.randomElement() {
            // Three options fit under a notification.
            let options = ([gap.answer] + gap.wrong.shuffled().prefix(2).map(\.text)).shuffled()
            var question = make(card, "gap_choice", "Which one fits?", gap.sentence, nil, options, gap.answer)
            question.notes = Dictionary(options.map { ($0, gap.explanation(for: $0) ?? "") }) { first, _ in first }
            return question
        }
        let toNative = Bool.random()
        let answer = toNative ? meaning : card.visibleForm
        let prepared = toNative ? (card.choices?.meanings ?? []).map { short($0.text) }.filter { $0 != answer } : []
        let wrong = prepared.count >= 2
            ? Array(Set(prepared).shuffled().prefix(2))
            // Nothing checks a quiz answer again, so a synonym must never count as wrong.
            : others.similar(
                to: card, option: { toNative ? short($0.translation) : $0.visibleForm }, count: 2, mayShareMeaning: false)
        guard wrong.count == 2 else { return nil }
        let options = ([answer] + wrong).shuffled()
        return toNative
            ? make(card, "recognition", "What does it mean?", card.visibleForm, nil, options, answer)
            : make(card, "reverse_recognition", "How do you say it in \(card.language.displayName)?", meaning, nil, options, answer)
    }

    private static func make(
        _ card: Card, _ type: String, _ ask: String, _ prompt: String, _ hint: String?,
        _ options: [String], _ answer: String
    ) -> QuizQuestion {
        QuizQuestion(
            id: UUID().uuidString, cardId: card.id, type: type, ask: ask, prompt: prompt, hint: hint,
            options: options, answer: answer, solution: "\(card.visibleForm) = \(short(card.translation))",
            example: card.example
        )
    }

    /// Notification buttons are narrow: the first meanings that fit.
    static func short(_ translation: String) -> String {
        var result = ""
        for part in translation.components(separatedBy: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if result.isEmpty { result = part } else if result.count + part.count < 26 { result += "; " + part } else { break }
        }
        return result
    }
}
