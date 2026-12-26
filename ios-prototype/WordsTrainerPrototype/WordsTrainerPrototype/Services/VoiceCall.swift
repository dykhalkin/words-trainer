import AVFoundation
import Observation

/// One live call with the voice tutor. Everything specific to the voice provider is in this file.
@MainActor
@Observable
final class VoiceCall {
    enum State { case connecting, live, ended }

    struct Line: Identifiable {
        let id = UUID()
        let isLearner: Bool
        var text: String
    }

    private(set) var state = State.connecting
    private(set) var lines: [Line] = []
    private(set) var secondsLeft: Int
    /// The call reached the tutor, so the server has a result for it.
    private(set) var wasLive = false
    var isMuted = false

    @ObservationIgnored private let call: TalkCallDTO
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var audio: VoiceAudio?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var lastInterruption = -1
    @ObservationIgnored private var closingSent = false

    /// The tutor gets this much time to finish the lesson politely.
    private static let closingSeconds = 45

    init(call: TalkCallDTO) {
        self.call = call
        secondsLeft = call.maxSeconds
    }

    static func microphoneAllowed() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() throws {
        guard let url = URL(string: call.url) else { throw APIClientError.invalidURL }
        let (microphone, feed) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(50))
        let audio = try VoiceAudio(sampleRate: call.sampleRate) { feed.yield($0) }
        audio.onInterrupted = { [weak self] in MainActor.assumeIsolated { self?.end() } }
        self.audio = audio
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.maximumMessageSize = 16 * 1024 * 1024
        self.socket = socket
        socket.resume()

        tasks = [
            Task { [weak self] in
                try? await socket.send(.string(self?.call.opening ?? ""))
                do {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        if case .string(let text) = message { self?.handle(text) }
                    }
                } catch {
                    self?.end()
                }
            },
            // One task sends the microphone, so the pieces stay in order.
            Task { [weak self] in
                for await piece in microphone {
                    guard let self, self.state == .live else { continue }
                    let sound = self.isMuted ? Data(count: piece.count) : piece
                    try? await socket.send(.string(#"{"user_audio_chunk":"\#(sound.base64EncodedString())"}"#))
                }
            },
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                if self?.state == .connecting { self?.end() }
            }
        ]
    }

    func end() {
        guard state != .ended else { return }
        state = .ended
        tasks.forEach { $0.cancel() }
        socket?.cancel(with: .normalClosure, reason: nil)
        audio?.stop()
        audio = nil
    }

    private func becomeLive() {
        guard state == .connecting else { return }
        do { try audio?.start() } catch { return end() }
        state = .live
        wasLive = true
        let finish = ContinuousClock.now + .seconds(call.maxSeconds)
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.state == .live else { return }
                self.secondsLeft = max(0, Int((finish - ContinuousClock.now).components.seconds))
                if self.secondsLeft <= Self.closingSeconds, !self.closingSent {
                    self.closingSent = true
                    try? await self.socket?.send(.string(self.call.closing))
                }
                if self.secondsLeft == 0 { return self.end() }
            }
        })
    }

    private func handle(_ text: String) {
        guard state != .ended, let event = try? JSONDecoder().decode(Event.self, from: Data(text.utf8)) else { return }
        switch event.type {
        case "conversation_initiation_metadata":
            becomeLive()
        case "audio":
            guard let sound = event.audio, sound.id > lastInterruption,
                  let data = Data(base64Encoded: sound.base64) else { return }
            audio?.play(data)
        case "interruption":
            lastInterruption = event.interruption?.id ?? lastInterruption
            audio?.stopPlaying()
        case "user_transcript":
            if let said = event.learner?.text { lines.append(Line(isLearner: true, text: said)) }
        case "agent_response":
            if let said = event.tutor?.text { lines.append(Line(isLearner: false, text: said)) }
        case "agent_response_correction":
            // What the tutor had really said before it was interrupted.
            if let said = event.correction?.text, let last = lines.lastIndex(where: { !$0.isLearner }) {
                lines[last].text = said
            }
        case "ping":
            if let id = event.ping?.id {
                let socket = socket
                Task { try? await socket?.send(.string(#"{"type":"pong","event_id":\#(id)}"#)) }
            }
        default:
            break
        }
    }

    private struct Event: Decodable {
        struct Sound: Decodable {
            let base64: String
            let id: Int
            enum CodingKeys: String, CodingKey { case base64 = "audio_base_64", id = "event_id" }
        }
        struct Number: Decodable {
            let id: Int
            enum CodingKeys: String, CodingKey { case id = "event_id" }
        }
        struct Learner: Decodable {
            let text: String
            enum CodingKeys: String, CodingKey { case text = "user_transcript" }
        }
        struct Tutor: Decodable {
            let text: String
            enum CodingKeys: String, CodingKey { case text = "agent_response" }
        }
        struct Correction: Decodable {
            let text: String
            enum CodingKeys: String, CodingKey { case text = "corrected_agent_response" }
        }

        let type: String
        let audio: Sound?
        let interruption: Number?
        let ping: Number?
        let learner: Learner?
        let tutor: Tutor?
        let correction: Correction?

        enum CodingKeys: String, CodingKey {
            case type
            case audio = "audio_event"
            case interruption = "interruption_event"
            case ping = "ping_event"
            case learner = "user_transcription_event"
            case tutor = "agent_response_event"
            case correction = "agent_response_correction_event"
        }
    }
}
