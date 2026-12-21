import Foundation

enum APIClientError: LocalizedError {
    case notConfigured
    case invalidURL
    case unauthorized
    case aiUnavailable(String)
    case httpError(Int, String)
    case networkUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Server connection is not configured."
        case .invalidURL: return "Invalid server URL."
        case .unauthorized: return "Invalid Bearer token (401 Unauthorized)."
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

    func fetchBootstrap(config: ServerConnectionConfig) async throws -> BootstrapResponseDTO {
        let request = try makeRequest(path: "/api/v1/bootstrap", method: "GET", config: config)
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
        case 503:
            let detail = String(data: data, encoding: .utf8) ?? "AI grading unavailable"
            throw APIClientError.aiUnavailable(detail)
        default:
            let detail = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIClientError.httpError(http.statusCode, detail)
        }
    }
}
