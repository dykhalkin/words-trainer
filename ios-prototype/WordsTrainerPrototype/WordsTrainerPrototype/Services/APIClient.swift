import Foundation

enum APIClientError: LocalizedError {
    case notConfigured
    case invalidURL
    case unauthorized
    case invalidCode
    case tooManyRequests
    case aiUnavailable(String)
    case httpError(Int, String)
    case networkUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Server connection is not configured."
        case .invalidURL: return "Invalid server URL."
        case .unauthorized: return "This device is not connected. Get a new code in the Telegram bot: /app."
        case .invalidCode: return "This code is wrong or has expired. Get a new one in the bot: /app."
        case .tooManyRequests: return "Too many attempts. Try again in 10 minutes."
        case .aiUnavailable(let detail): return detail
        case .httpError(let code, let detail): return "Server error (\(code)): \(detail)"
        case .networkUnavailable(let detail): return "Offline: \(detail)"
        }
    }
}

final class APIClient {
    private let session: URLSession
    /// The tutor may call several tools, and grading may switch to a backup model.
    private let aiSession: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)

        let aiConfig = URLSessionConfiguration.default
        aiConfig.timeoutIntervalForRequest = 120
        aiConfig.timeoutIntervalForResource = 120
        aiConfig.waitsForConnectivity = false
        self.aiSession = URLSession(configuration: aiConfig)
    }

    struct HealthResponseDTO: Codable {
        let status: String
        let aiGradingAvailable: Bool
        let serverTime: String

        enum CodingKeys: String, CodingKey {
            case status
            case aiGradingAvailable = "ai_grading_available"
            case serverTime = "server_time"
        }
    }

    func checkHealth(config: ServerConnectionConfig) async throws -> HealthResponseDTO {
        guard let base = config.normalizedBaseURL,
              let url = URL(string: base.absoluteString + "/api/v1/health") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data = try await perform(request)
        return try JSONDecoder().decode(HealthResponseDTO.self, from: data)
    }

    /// Swaps a one-time code from the Telegram bot for this device's own token.
    func pair(code: String, deviceName: String, config: ServerConnectionConfig) async throws -> PairResponseDTO {
        guard let base = config.normalizedBaseURL,
              let url = URL(string: base.absoluteString + "/api/v1/pair") else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PairRequestDTO(code: code, deviceName: deviceName))
        do {
            return try JSONDecoder().decode(PairResponseDTO.self, from: try await perform(request))
        } catch APIClientError.unauthorized {
            throw APIClientError.invalidCode
        }
    }

    func fetchBootstrap(config: ServerConnectionConfig, quizIsOn: Bool) async throws -> BootstrapResponseDTO {
        var request = try makeRequest(path: "/api/v1/bootstrap", method: "GET", config: config)
        request.setValue(quizIsOn ? "on" : "off", forHTTPHeaderField: "X-AiLang-Quiz")
        let data = try await perform(request)
        return try JSONDecoder().decode(BootstrapResponseDTO.self, from: data)
    }

    func syncOutbox(_ outbox: OfflineOutbox, config: ServerConnectionConfig) async throws -> SyncBatchResponseDTO {
        var request = try makeRequest(path: "/api/v1/sync/reviews", method: "POST", config: config)
        request.httpBody = try JSONEncoder().encode(outbox)
        let data = try await perform(request)
        return try JSONDecoder().decode(SyncBatchResponseDTO.self, from: data)
    }

    func gradeSemantic(_ payload: GradeSemanticRequestDTO, config: ServerConnectionConfig) async throws -> GradeSemanticResponseDTO {
        var request = try makeRequest(path: "/api/v1/grade-semantic", method: "POST", config: config)
        request.httpBody = try JSONEncoder().encode(payload)
        let data = try await perform(request, using: aiSession)
        return try JSONDecoder().decode(GradeSemanticResponseDTO.self, from: data)
    }

    func sendTutorMessage(_ payload: TutorMessageRequestDTO, config: ServerConnectionConfig) async throws -> TutorReplyDTO {
        var request = try makeRequest(path: "/api/v1/tutor/messages", method: "POST", config: config)
        request.httpBody = try JSONEncoder().encode(payload)
        let data = try await perform(request, using: aiSession)
        return try JSONDecoder().decode(TutorReplyDTO.self, from: data)
    }

    func resolveProposal(id: String, accept: Bool, config: ServerConnectionConfig) async throws -> ResolveProposalResponseDTO {
        var request = try makeRequest(path: "/api/v1/tutor/proposals/\(id)", method: "POST", config: config)
        request.httpBody = try JSONEncoder().encode(ResolveProposalRequestDTO(accept: accept))
        let data = try await perform(request)
        return try JSONDecoder().decode(ResolveProposalResponseDTO.self, from: data)
    }

    func setTutorReview(_ allowed: Bool, config: ServerConnectionConfig) async throws -> Bool {
        var request = try makeRequest(path: "/api/v1/privacy", method: "POST", config: config)
        request.httpBody = try JSONEncoder().encode(PrivacyDTO(tutorReview: allowed))
        let data = try await perform(request)
        return try JSONDecoder().decode(PrivacyDTO.self, from: data).tutorReview
    }

    func talkToday(config: ServerConnectionConfig) async throws -> TalkTodayDTO {
        let request = try makeRequest(path: "/api/v1/talk", method: "GET", config: config)
        return try JSONDecoder().decode(TalkTodayDTO.self, from: try await perform(request, using: aiSession))
    }

    func startTalk(id: String, config: ServerConnectionConfig) async throws -> TalkCallDTO {
        let request = try makeRequest(path: "/api/v1/talk/\(id)/start", method: "POST", config: config)
        return try JSONDecoder().decode(TalkCallDTO.self, from: try await perform(request, using: aiSession))
    }

    /// The status is "processing" until the result is ready.
    func finishTalk(id: String, config: ServerConnectionConfig) async throws -> TalkOutcomeDTO {
        let request = try makeRequest(path: "/api/v1/talk/\(id)/finish", method: "POST", config: config)
        return try JSONDecoder().decode(TalkOutcomeDTO.self, from: try await perform(request, using: aiSession))
    }

    /// Goes on without the result of a call that couldn't be checked.
    func skipTalkResult(id: String, config: ServerConnectionConfig) async throws {
        _ = try await perform(try makeRequest(path: "/api/v1/talk/\(id)/skip", method: "POST", config: config), using: aiSession)
    }

    private func makeRequest(path: String, method: String, config: ServerConnectionConfig) throws -> URLRequest {
        guard config.isConfigured, let base = config.normalizedBaseURL else {
            throw APIClientError.notConfigured
        }
        guard let url = URL(string: base.absoluteString + path) else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(config.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func perform(_ request: URLRequest, using override: URLSession? = nil) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await (override ?? session).data(for: request)
        } catch {
            throw APIClientError.networkUnavailable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.networkUnavailable("Invalid server response")
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw APIClientError.unauthorized
        case 429:
            throw APIClientError.tooManyRequests
        case 503:
            let detail = String(data: data, encoding: .utf8) ?? "AI grading unavailable"
            throw APIClientError.aiUnavailable(detail)
        default:
            let detail = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIClientError.httpError(http.statusCode, detail)
        }
    }
}
