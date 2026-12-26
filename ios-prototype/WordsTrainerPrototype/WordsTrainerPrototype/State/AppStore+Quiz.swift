import Foundation
import WidgetKit

/// The Lock Screen quiz: notifications with answer buttons and the widget.
@MainActor
extension AppStore {
    /// Rebuilds the coming questions. Call it after words, answers or settings change.
    func refreshQuiz() {
        let previous = quizRefresh
        quizRefresh = Task {
            await previous?.value
            let allowed = await QuizNotifications.isAllowed()
            quizNotificationsAllowed = allowed
            let usable = accessRevoked ? [] : cards
            let memory = QuizMemory.load()
            let dates = allowed ? QuizPlanner.slots(quizSettings) : []
            let plan = zip(dates, QuizPlanner.questions(for: dates, cards: usable, memory: memory))
                .compactMap { date, question in question.map { (date: date, question: $0) } }
            await QuizNotifications.schedule(plan)
            nextQuizDates = plan.prefix(3).map(\.date)

            // About one widget question for each 20 minutes of a day.
            let widgetDates = (0..<60).map { Date.now.addingTimeInterval(Double($0) * 1200) }
            SharedQuizStore.save(QuizPlanner.questions(for: widgetDates, cards: usable, memory: memory, sentences: false).compactMap { $0 })
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func setQuiz(_ settings: QuizSettings) async {
        var settings = settings
        if settings.isOn, !quizSettings.isOn, !(await QuizNotifications.askPermission()) {
            settings.isOn = false
        }
        let switched = settings.isOn != quizSettings.isOn
        quizSettings = settings
        settings.save()
        refreshQuiz()
        if switched { await syncWithServer() } // Tells the server whether to pause chat reminders.
    }

    func nextQuizQuestion(excluding question: QuizQuestion? = nil) -> QuizQuestion? {
        var memory = QuizMemory.load()
        if let question { memory.asked[question.cardId] = .now }
        return QuizPlanner.questions(for: [.now], cards: cards, memory: memory).first ?? nil
    }

    func sendTestQuiz() async {
        guard let question = nextQuizQuestion() else { return }
        // In line with the rebuilds: both replace the whole set of answer buttons.
        let previous = quizRefresh
        let sending = Task {
            await previous?.value
            await QuizNotifications.sendSoon(question)
        }
        quizRefresh = sending
        await sending.value
    }

    func openQuiz(_ question: QuizQuestion) {
        guard activeSession == nil else {
            showToast("Finish this session first.")
            return
        }
        quizQuestion = question
    }

    func openQuiz(url: URL) {
        if let question = QuizQuestion(url: url) { openQuiz(question) }
    }

    /// Records the answer once and returns whether it was right.
    @discardableResult
    func answerQuiz(_ question: QuizQuestion, option: String) -> Bool {
        let correct = option == question.answer
        var memory = QuizMemory.load()
        if memory.record(question, correct: correct) {
            memory.save()
            recordQuizAnswer(question, option: option, correct: correct)
        }
        QuizNotifications.removeDelivered(question)
        refreshQuiz()
        return correct
    }

    func answerQuizFromNotification(_ question: QuizQuestion, option: String) async {
        answerQuiz(question, option: option)
        await QuizNotifications.showResult(question, option: option)
        await quizRefresh?.value
        await flushOutboxOnly()
    }
}
