import Observation
import SwiftUI

/// The way through one voice lesson: old mistakes, today's words, the goal, the call, the result.
@MainActor
@Observable
final class TalkModel {
    enum Stage {
        case loading
        case problem(String)
        case recap, words, goal
        case calling(VoiceCall)
        case checking
        case result(TalkResult)
        case tooShort
    }

    private(set) var stage = Stage.loading
    private(set) var today: TalkTodayDTO?
    private(set) var microphoneDenied = false
    private(set) var isStarting = false
    /// The check of a finished call failed; the learner may go on without it.
    private(set) var canSkipResult = false
    @ObservationIgnored private var isClosed = false
    /// A finished call whose result still has to be fetched.
    @ObservationIgnored private var openLesson: String?
    @ObservationIgnored private let config: ServerConnectionConfig
    @ObservationIgnored private let api = APIClient()

    init(config: ServerConnectionConfig) {
        self.config = config
    }

    var plan: TalkPlan? { today?.lesson?.plan }
    var minutesLeft: Int { (today?.secondsLeft ?? 0) / 60 }

    func load() async {
        stage = .loading
        canSkipResult = false
        do {
            let today = try await api.talkToday(config: config)
            self.today = today
            if let waiting = openLesson ?? today.waitingForResult {
                openLesson = waiting
                return await fetchResult()
            }
            guard let plan = today.lesson?.plan else {
                stage = .problem("Add a few German cards first. Talk builds each lesson from them.")
                return
            }
            guard today.callOpen != true else {
                stage = .problem("Your last call is still being closed. Try again in a few minutes.")
                return
            }
            guard today.secondsLeft >= 60 else {
                stage = .problem(today.minutesPerDay == 0
                    ? "Talk is switched off for your account."
                    : "You have used today's \(today.minutesPerDay) live minutes. Come back tomorrow.")
                return
            }
            stage = plan.recap?.corrections.isEmpty == false ? .recap : .words
        } catch {
            stage = .problem("Couldn't load the lesson. Check your connection and try again.")
        }
    }

    /// The screen is gone: a call that is still being prepared must not open.
    func close() { isClosed = true }

    func skipResult() async {
        guard let id = openLesson else { return }
        stage = .loading
        do {
            try await api.skipTalkResult(id: id, config: config)
            openLesson = nil
            await load()
        } catch {
            stage = .problem("Couldn't skip the result. Check your connection and try again.")
        }
    }

    func showWords() { stage = .words }
    func showGoal() { stage = .goal }

    func startCall() async {
        guard let lesson = today?.lesson, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        microphoneDenied = !(await VoiceCall.microphoneAllowed())
        guard !microphoneDenied, !isClosed else { return }
        do {
            let call = VoiceCall(call: try await api.startTalk(id: lesson.id, config: config))
            guard !isClosed else { return }
            openLesson = lesson.id
            stage = .calling(call)
            try call.start()
        } catch APIClientError.httpError(409, _) {
            stage = .problem("Your live minutes for today are used up, or another call is still open. Try again later.")
        } catch {
            openLesson = nil
            stage = .problem("The call couldn't start. Try again in a moment.")
        }
    }

    func callEnded(_ call: VoiceCall) async {
        guard case .calling(let current) = stage, current === call else { return }
        if call.wasLive {
            await fetchResult()
        } else {
            openLesson = nil
            stage = .problem("The tutor couldn't be reached. Try again in a few minutes.")
        }
    }

    func fetchResult() async {
        guard let id = openLesson else { return }
        stage = .checking
        canSkipResult = false
        do {
            for _ in 0..<40 {
                let outcome = try await api.finishTalk(id: id, config: config)
                if outcome.status != "processing" {
                    openLesson = nil
                    stage = outcome.result.map(Stage.result) ?? .tooShort
                    return
                }
                try await Task.sleep(for: .seconds(2))
            }
            stage = .problem("Your result isn't ready yet. Your call is saved, so try again in a moment.")
        } catch is CancellationError {
        } catch APIClientError.aiUnavailable(let detail) where detail.contains("budget_exceeded") {
            stage = .problem("Your monthly tutor budget is used up, so this call can't be checked now.")
            canSkipResult = true
        } catch {
            stage = .problem("Couldn't get your result. Your call is saved, so try again in a moment.")
            canSkipResult = true
        }
    }
}
