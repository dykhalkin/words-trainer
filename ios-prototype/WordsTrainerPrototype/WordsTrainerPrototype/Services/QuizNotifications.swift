import UIKit
import UserNotifications

/// Schedules quiz questions on the phone itself, so they need neither the server nor a connection.
enum QuizNotifications {
    private static let prefix = "quiz-"
    /// Asked for with "Try one now"; rebuilding the plan must not remove it.
    private static let testPrefix = "quiztest-"
    private static let feedbackId = "quizfeedback"
    private static let questionKey = "question"
    private static var center: UNUserNotificationCenter { .current() }

    static func isAllowed() async -> Bool {
        [.authorized, .provisional, .ephemeral].contains(await center.notificationSettings().authorizationStatus)
    }

    static func askPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func schedule(_ plan: [(date: Date, question: QuizQuestion)]) async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let old = pending.filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        let delivered = await center.deliveredNotifications().filter { question(in: $0) != nil }
        let stale = delivered.filter { $0.date < .now.addingTimeInterval(-86_400) }.map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: stale)

        // Each question has its own buttons, so it needs its own category. Questions that are
        // still on the Lock Screen keep theirs.
        let shown = Set(delivered.map(\.request.identifier) + pending).subtracting(stale + old)
        let kept = await center.notificationCategories().filter { shown.contains($0.identifier) }
        center.setNotificationCategories(kept.union(plan.map { category(for: $0.question) }))
        for item in plan {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.date)
            await add(item.question, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
    }

    /// One question in a few seconds, to see how it looks on the Lock Screen.
    static func sendSoon(_ question: QuizQuestion, after seconds: TimeInterval = 8) async {
        let categories = await center.notificationCategories()
        center.setNotificationCategories(categories.union([category(for: question, prefix: testPrefix)]))
        await add(question, prefix: testPrefix, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
    }

    static func showResult(_ question: QuizQuestion, option: String) async {
        let content = UNMutableNotificationContent()
        content.title = option == question.answer ? "Correct ✓" : "Not quite. It's “\(question.answer)”"
        content.body = [question.notes?[option] ?? "", question.solution, question.example].filter { !$0.isEmpty }.joined(separator: "\n")
        content.threadIdentifier = "quiz"
        try? await center.add(UNNotificationRequest(identifier: feedbackId, content: content, trigger: nil))
    }

    static func removeDelivered(_ question: QuizQuestion) {
        center.removeDeliveredNotifications(withIdentifiers: [prefix + question.id, testPrefix + question.id])
    }

    static func question(in notification: UNNotification) -> QuizQuestion? {
        (notification.request.content.userInfo[questionKey] as? Data)
            .flatMap { try? JSONDecoder().decode(QuizQuestion.self, from: $0) }
    }

    static func isResult(_ notification: UNNotification) -> Bool {
        notification.request.identifier == feedbackId
    }

    private static func category(for question: QuizQuestion, prefix: String = prefix) -> UNNotificationCategory {
        // Without .authenticationRequired the buttons also work on a locked phone.
        let actions = question.options.enumerated().map {
            UNNotificationAction(identifier: String($0.offset), title: $0.element, options: [])
        }
        return UNNotificationCategory(identifier: prefix + question.id, actions: actions, intentIdentifiers: [])
    }

    private static func add(_ question: QuizQuestion, prefix: String = prefix, trigger: UNNotificationTrigger) async {
        let content = UNMutableNotificationContent()
        content.title = question.ask
        let choices = question.type == "noun_article" ? nil : question.options.joined(separator: "  ·  ")
        let word = question.prompt + (question.hint.map { " (\($0))" } ?? "")
        content.body = [word, choices].compactMap { $0 }.joined(separator: "\n")
        content.categoryIdentifier = prefix + question.id
        content.threadIdentifier = "quiz"
        // No sound: the question waits on the Lock Screen.
        if let data = try? JSONEncoder().encode(question) { content.userInfo = [questionKey: data] }
        try? await center.add(UNNotificationRequest(identifier: prefix + question.id, content: content, trigger: trigger))
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Created here because iOS starts the app without a window to deliver an answer.
    let store = AppStore()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let question = QuizNotifications.question(in: response.notification) else { return }
        if let index = Int(response.actionIdentifier), question.options.indices.contains(index) {
            await store.answerQuizFromNotification(question, option: question.options[index])
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            store.openQuiz(question)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        QuizNotifications.isResult(notification) ? [.banner, .list] : [.list]
    }
}
