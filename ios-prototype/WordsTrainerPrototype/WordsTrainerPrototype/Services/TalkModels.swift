import Foundation

struct TalkTodayDTO: Decodable {
    let secondsLeft: Int
    let minutesPerDay: Int
    let waitingForResult: String?
    let lesson: TalkLessonDTO?
    /// A call is not closed yet, so its minutes are still reserved.
    let callOpen: Bool?

    enum CodingKeys: String, CodingKey {
        case lesson
        case callOpen = "call_open"
        case secondsLeft = "seconds_left"
        case minutesPerDay = "minutes_per_day"
        case waitingForResult = "waiting_for_result"
    }
}

struct TalkLessonDTO: Decodable {
    let id: String
    let plan: TalkPlan
}

struct TalkPlan: Decodable {
    let words: [TalkWord]
    let mission: String
    let focus: String
    let recap: TalkRecap?
}

struct TalkWord: Decodable, Identifiable {
    var id: Int { wordId }
    let wordId: Int
    let form: String
    let translation: String
    let example: String

    enum CodingKeys: String, CodingKey {
        case form, translation, example
        case wordId = "word_id"
    }
}

struct TalkRecap: Decodable {
    let corrections: [TalkCorrection]
    let better: String
}

struct TalkCorrection: Decodable, Hashable {
    let said: String
    let correct: String
    let why: String
}

/// What the app needs to open one call. The server has already put the lesson into `opening`.
struct TalkCallDTO: Decodable {
    let url: String
    let maxSeconds: Int
    let sampleRate: Double
    let opening: String
    let closing: String

    enum CodingKeys: String, CodingKey {
        case url, opening, closing
        case maxSeconds = "max_seconds"
        case sampleRate = "sample_rate"
    }
}

struct TalkOutcomeDTO: Decodable {
    let status: String
    let result: TalkResult?
}

struct TalkResult: Decodable {
    let words: [TalkWordResult]
    let corrections: [TalkCorrection]
    let newWords: [TalkNewWord]
    let wentWell: String
    let nextFocus: String
    let nextMission: String

    enum CodingKeys: String, CodingKey {
        case words, corrections
        case newWords = "new_words"
        case wentWell = "went_well"
        case nextFocus = "next_focus"
        case nextMission = "next_mission"
    }
}

struct TalkWordResult: Decodable, Identifiable {
    var id: Int { wordId }
    let wordId: Int
    let form: String
    let status: String
    let sentence: String

    enum CodingKeys: String, CodingKey {
        case form, status, sentence
        case wordId = "word_id"
    }
}

struct TalkNewWord: Decodable, Hashable {
    let text: String
    let reason: String
}
