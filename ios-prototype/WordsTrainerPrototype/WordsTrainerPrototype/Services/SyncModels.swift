import Foundation

// MARK: - Connection Config

struct ServerConnectionConfig: Codable, Equatable {
    /// Comes from `WORDS_SERVER_ADDRESS` in Config/Local.xcconfig, with or without a scheme.
    static let defaultBaseURL: String = {
        let address = Bundle.main.object(forInfoDictionaryKey: "WordsServerAddress") as? String ?? ""
        if address.contains("://") { return address }
        return "http://" + (address.isEmpty ? "127.0.0.1:8080" : address)
    }()

    var baseURL: String = ServerConnectionConfig.defaultBaseURL
    var bearerToken: String = ""
    var useServerBackend: Bool = false

    var normalizedBaseURL: URL? {
        var trimmed = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        if let range = trimmed.range(of: "/api/v1", options: .caseInsensitive) {
            trimmed = String(trimmed[..<range.lowerBound])
        }
        guard let url = URL(string: trimmed), let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    var isConfigured: Bool {
        useServerBackend && normalizedBaseURL != nil && !bearerToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Pairing DTOs

struct PairRequestDTO: Codable {
    let code: String
    let deviceName: String

    enum CodingKeys: String, CodingKey {
        case code
        case deviceName = "device_name"
    }
}

struct PairResponseDTO: Codable {
    let token: String
    let learnerId: Int
    let learnerName: String

    enum CodingKeys: String, CodingKey {
        case token
        case learnerId = "learner_id"
        case learnerName = "learner_name"
    }
}

// MARK: - Bootstrap Response DTOs (Server Source of Truth)

struct BootstrapResponseDTO: Codable {
    let serverTime: String
    let learner: LearnerDTO
    let decks: [DeckDTO]
    let cards: [CardDTO]
    let stats: StatsContainerDTO
    let reports: [ReportDTO]

    enum CodingKeys: String, CodingKey {
        case serverTime = "server_time"
        case learner, decks, cards, stats, reports
    }
}

struct LearnerDTO: Codable {
    let id: Int
    let name: String
    let timezone: String
    let aiGradingAvailable: Bool
    let tutorAvailable: Bool? // absent in snapshots cached before the tutor endpoint existed
    let tutorReview: Bool? // absent until the server supports reviews of tutor conversations
    let talkAvailable: Bool? // absent until the server supports voice lessons

    enum CodingKeys: String, CodingKey {
        case id, name, timezone
        case aiGradingAvailable = "ai_grading_available"
        case tutorAvailable = "tutor_available"
        case tutorReview = "tutor_review"
        case talkAvailable = "talk_available"
    }
}

struct DeckDTO: Codable {
    let id: Int
    let language: String
    let name: String
    let isArchive: Bool
    let activeCount: Int
    let dueCount: Int
    let newCount: Int

    enum CodingKeys: String, CodingKey {
        case id, language, name
        case isArchive = "is_archive"
        case activeCount = "active_count"
        case dueCount = "due_count"
        case newCount = "new_count"
    }
}

struct VerbStripDTO: Codable {
    let praesens: String
    let perfekt: String
    let praeteritum: String
}

struct VerbFormDTO: Codable {
    let tense: String
    let person: String
    let expectedForm: String
    let acceptedWithSubject: [String]

    enum CodingKeys: String, CodingKey {
        case tense, person
        case expectedForm = "expected_form"
        case acceptedWithSubject = "accepted_with_subject"
    }
}

struct ClozeDTO: Codable {
    let sentenceWithBlank: String
    let blankAnswer: String

    enum CodingKeys: String, CodingKey {
        case sentenceWithBlank = "sentence_with_blank"
        case blankAnswer = "blank_answer"
    }
}

/// Prepared by the server: sentences and wrong options that are hard to tell apart.
struct ChoiceSetDTO: Codable, Hashable {
    struct Wrong: Codable, Hashable {
        let text: String
        let why: String
    }

    struct Gap: Codable, Hashable {
        let sentence: String
        let answer: String
        let why: String
        let wrong: [Wrong]

        var options: [String] { [answer] + wrong.map(\.text) }

        func explanation(for option: String) -> String? {
            option == answer ? why : wrong.first { $0.text == option }?.why
        }
    }

    struct Meaning: Codable, Hashable {
        let text: String
        let word: String
    }

    let gaps: [Gap]
    let meanings: [Meaning]
}

struct CardDTO: Codable {
    let id: Int
    let deckId: Int
    let language: String
    let dictionaryForm: String
    let recallForm: String?
    let visibleForm: String
    let kind: String
    let translation: String
    let sense: String
    let usageContext: String
    let example: String
    let pronunciation: String
    let government: String?
    let article: String?
    let singularBare: String?
    let pluralFull: String?
    let isPluralRecall: Bool
    let phraseType: String?
    let verbStrip: VerbStripDTO?
    let verbForms: [VerbFormDTO]
    let cloze: ClozeDTO?
    let choices: ChoiceSetDTO? // absent until the server has prepared it
    let acceptedAliases: [String]
    let status: String
    let stage: String
    let streak: Int
    let lapses: Int
    let ease: Double
    let intervalDays: Double
    let dueAt: String?
    let isDue: Bool

    enum CodingKeys: String, CodingKey {
        case id, language, kind, translation, sense, example, pronunciation, government, article, status, stage, streak, lapses, ease, cloze, choices
        case deckId = "deck_id"
        case dictionaryForm = "dictionary_form"
        case recallForm = "recall_form"
        case visibleForm = "visible_form"
        case usageContext = "usage_context"
        case singularBare = "singular_bare"
        case pluralFull = "plural_full"
        case isPluralRecall = "is_plural_recall"
        case phraseType = "phrase_type"
        case verbStrip = "verb_strip"
        case verbForms = "verb_forms"
        case acceptedAliases = "accepted_aliases"
        case intervalDays = "interval_days"
        case dueAt = "due_at"
        case isDue = "is_due"
    }
}

struct StatsContainerDTO: Codable {
    let overall: StatsSnapshotDTO
    let byDeck: [String: StatsSnapshotDTO]

    enum CodingKeys: String, CodingKey {
        case overall
        case byDeck = "by_deck"
    }
}

struct StatsSnapshotDTO: Codable {
    let wordsTotal: Int
    let wordsNew: Int
    let wordsStudied: Int
    let dueNow: Int
    let needsFix: Int
    let archived: Int
    let today: TodayStatsDTO
    let reviewsLast7d: WeeklySummaryDTO
    let dailyActivity: [DailyActivityDTO]

    enum CodingKeys: String, CodingKey {
        case wordsTotal = "words_total"
        case wordsNew = "words_new"
        case wordsStudied = "words_studied"
        case dueNow = "due_now"
        case needsFix = "needs_fix"
        case archived, today
        case reviewsLast7d = "reviews_last_7d"
        case dailyActivity = "daily_activity"
    }
}

struct TodayStatsDTO: Codable {
    let reviewAttempts: Int
    let uniqueWords: Int

    enum CodingKeys: String, CodingKey {
        case reviewAttempts = "review_attempts"
        case uniqueWords = "unique_words"
    }
}

struct WeeklySummaryDTO: Codable {
    let count: Int
    let correct: Int
    let accuracy: Double?
}

struct DailyActivityDTO: Codable {
    let date: String
    let reviewAttempts: Int
    let uniqueWords: Int

    enum CodingKeys: String, CodingKey {
        case date
        case reviewAttempts = "review_attempts"
        case uniqueWords = "unique_words"
    }
}

struct ReportDTO: Codable {
    let id: Int
    let wordId: Int
    let lemma: String
    let deckName: String
    let category: String
    let reason: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, lemma, category, reason
        case wordId = "word_id"
        case deckName = "deck_name"
        case createdAt = "created_at"
    }
}

// MARK: - Semantic Grading DTOs

struct GradeSemanticRequestDTO: Codable {
    let wordId: Int
    let exerciseType: String
    let prompt: String
    let answerLanguage: String
    let options: [String]
    let hint: String?
    let responseMode: String
    let objective: String
    let answer: String
    let expectedAnswer: String // lets the server settle plain typos without AI
    let visibleConstraints: [String: String] // e.g. the tense and person of a verb form

    enum CodingKeys: String, CodingKey {
        case prompt, options, hint, objective, answer
        case expectedAnswer = "expected_answer"
        case visibleConstraints = "visible_constraints"
        case wordId = "word_id"
        case exerciseType = "exercise_type"
        case answerLanguage = "answer_language"
        case responseMode = "response_mode"
    }
}

struct GradeSemanticResponseDTO: Codable {
    let status: String
    let decision: String
    let taskValid: Bool
    let targetReproduced: Bool
    let quality: Int
    let countedAsAssessed: Bool
    let countedAsCorrect: Bool
    let neutralReason: String?
    let feedback: String
    let correctedAnswer: String?
    let comparisonExpression: String?
    let gradingSource: String?

    enum CodingKeys: String, CodingKey {
        case status, decision, quality, feedback
        case gradingSource = "grading_source"
        case taskValid = "task_valid"
        case targetReproduced = "target_reproduced"
        case countedAsAssessed = "counted_as_assessed"
        case countedAsCorrect = "counted_as_correct"
        case neutralReason = "neutral_reason"
        case correctedAnswer = "corrected_answer"
        case comparisonExpression = "comparison_expression"
    }
}

// MARK: - Tutor DTOs

/// Send either `text` or `explainTaskId`, never both.
struct TutorMessageRequestDTO: Codable {
    var text: String? = nil
    var explainTaskId: String? = nil
    let language: String

    enum CodingKeys: String, CodingKey {
        case text, language
        case explainTaskId = "explain_task_id"
    }
}

struct TutorReplyDTO: Codable {
    let text: String
    let proposals: [TutorProposalDTO]
}

struct TutorProposalDTO: Codable {
    let id: String
    let language: String
    let deckName: String
    let cards: [TutorProposalCardDTO]

    enum CodingKeys: String, CodingKey {
        case id, language, cards
        case deckName = "deck_name"
    }
}

struct TutorProposalCardDTO: Codable {
    let dictionaryForm: String
    let kind: String
    let translation: String
    let sense: String
    let usageContext: String
    let government: String?
    let example: String
    let pronunciation: String
    let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case kind, translation, sense, government, example, pronunciation, warnings
        case dictionaryForm = "dictionary_form"
        case usageContext = "usage_context"
    }
}

struct PrivacyDTO: Codable {
    let tutorReview: Bool

    enum CodingKeys: String, CodingKey {
        case tutorReview = "tutor_review"
    }
}

struct ResolveProposalRequestDTO: Codable {
    let accept: Bool
}

struct ResolveProposalResponseDTO: Codable {
    let status: String
    let added: Int
    let alreadyExisted: Int

    enum CodingKeys: String, CodingKey {
        case status, added
        case alreadyExisted = "already_existed"
    }
}

// MARK: - Offline Outbox & Sync DTOs

struct OutboxReviewEvent: Codable, Identifiable {
    var id: String { clientEventId }
    let clientEventId: String
    let wordId: Int
    let deckId: Int?
    let exerciseType: String
    let responseMode: String
    let answerLanguage: String?
    let prompt: String
    let expectedAnswer: String
    let answer: String
    let status: String
    let quality: Int
    let affectsSchedule: Bool
    let gradingSource: String
    let graderFeedback: String?
    let answeredAt: String

    enum CodingKeys: String, CodingKey {
        case prompt, answer, status, quality
        case clientEventId = "client_event_id"
        case wordId = "word_id"
        case deckId = "deck_id"
        case exerciseType = "exercise_type"
        case responseMode = "response_mode"
        case answerLanguage = "answer_language"
        case expectedAnswer = "expected_answer"
        case affectsSchedule = "affects_schedule"
        case gradingSource = "grading_source"
        case graderFeedback = "grader_feedback"
        case answeredAt = "answered_at"
    }
}

struct OutboxArchiveEvent: Codable, Identifiable {
    var id: String { clientEventId }
    let clientEventId: String
    let wordId: Int

    enum CodingKeys: String, CodingKey {
        case clientEventId = "client_event_id"
        case wordId = "word_id"
    }
}

struct OutboxReportEvent: Codable, Identifiable {
    var id: String { clientEventId }
    let clientEventId: String
    let taskId: String?
    let wordId: Int
    let category: String
    var comment: String?

    enum CodingKeys: String, CodingKey {
        case category, comment
        case clientEventId = "client_event_id"
        case taskId = "task_id"
        case wordId = "word_id"
    }
}

struct OfflineOutbox: Codable {
    var reviews: [OutboxReviewEvent] = []
    var archives: [OutboxArchiveEvent] = []
    var reports: [OutboxReportEvent] = []

    var totalCount: Int {
        reviews.count + archives.count + reports.count
    }

    var isEmpty: Bool {
        totalCount == 0
    }
}

struct SyncBatchResponseDTO: Codable {
    let syncedEventIds: [String]
    let skippedEventIds: [String]
    let serverTime: String

    enum CodingKeys: String, CodingKey {
        case syncedEventIds = "synced_event_ids"
        case skippedEventIds = "skipped_event_ids"
        case serverTime = "server_time"
    }
}

struct CachedBootstrapEnvelope: Codable {
    let cachedAt: Date
    let payload: BootstrapResponseDTO
}

// MARK: - Deterministic UUID Mapping for Server Integer IDs

enum ServerIDMapper {
    static func deckUUID(serverId: Int) -> UUID {
        let hex = String(format: "%012x", max(0, serverId))
        return UUID(uuidString: "00000001-0000-0000-0000-\(hex)") ?? UUID()
    }

    static func cardUUID(serverId: Int) -> UUID {
        let hex = String(format: "%012x", max(0, serverId))
        return UUID(uuidString: "00000002-0000-0000-0000-\(hex)") ?? UUID()
    }
}

extension CardKind {
    init(serverValue: String) {
        switch serverValue {
        case "noun": self = .noun
        case "verb": self = .verb
        case "verb_prep": self = .verbWithGovernment
        case "phrase": self = .phrase
        default: self = .other
        }
    }
}
