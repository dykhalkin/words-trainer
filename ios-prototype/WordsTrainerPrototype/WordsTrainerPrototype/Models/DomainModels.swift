import Foundation
import SwiftUI

// MARK: - Languages & Levels

enum LanguageCode: String, CaseIterable, Identifiable, Codable {
    case de
    case en
    case es

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .de: return "German"
        case .en: return "English"
        case .es: return "Spanish"
        }
    }

    var shortCode: String {
        rawValue.uppercased()
    }

    var flag: String {
        switch self {
        case .de: return "🇩🇪"
        case .en: return "🇬🇧"
        case .es: return "🇪🇸"
        }
    }

    var cefrLevel: CEFRLevel {
        switch self {
        case .de: return .b1
        case .en: return .b2
        case .es: return .a1
        }
    }

    var isReferenceGrammarPack: Bool {
        self == .de
    }

    var quickCharacters: [String] {
        switch self {
        case .de: return ["ä", "ö", "ü", "ß"]
        case .es: return ["á", "é", "í", "ó", "ú", "ñ", "¿", "¡"]
        case .en: return []
        }
    }

    var accentColor: Color {
        switch self {
        case .de: return Color(red: 0.84, green: 0.45, blue: 0.12) // warm amber
        case .en: return Color(red: 0.22, green: 0.44, blue: 0.84) // crisp cobalt
        case .es: return Color(red: 0.78, green: 0.24, blue: 0.34) // terracotta rose
        }
    }

    var realSpeechBaseURL: String {
        switch self {
        case .de: return "https://youglish.com/pronounce/%@/german"
        case .en: return "https://youglish.com/pronounce/%@/english"
        case .es: return "https://youglish.com/pronounce/%@/spanish"
        }
    }
}

enum CEFRLevel: String, Codable {
    case a1 = "A1"
    case a2 = "A2"
    case b1 = "B1"
    case b2 = "B2"
    case c1 = "C1"

    var isBeginner: Bool {
        self == .a1 || self == .a2
    }

    var summaryLabel: String {
        switch self {
        case .a1: return "A1 · Foundations"
        case .a2: return "A2 · Elementary"
        case .b1: return "B1 · Intermediate"
        case .b2: return "B2 · Upper-Intermediate"
        case .c1: return "C1 · Advanced"
        }
    }
}

// MARK: - Decks & Cards

struct Deck: Identifiable, Hashable {
    let id: UUID
    var serverId: Int? = nil
    let language: LanguageCode
    let name: String
    let subtitle: String
    let isArchive: Bool
}

enum CardKind: String, Codable {
    case noun
    case verb
    case verbWithGovernment
    case phrase
    case other

    var displayLabel: String {
        switch self {
        case .noun: return "Noun"
        case .verb: return "Verb"
        case .verbWithGovernment: return "Verb + gov."
        case .phrase: return "Phrase"
        case .other: return "Word"
        }
    }
}

enum PhraseType: String, Codable {
    case fixed
    case collocation
    case frame
}

enum CardStatus: String, Codable {
    case active
    case needsFix
    case archived
}

enum LearningStage: String, CaseIterable, Identifiable, Codable {
    case new = "New"
    case relearning = "Relearning"
    case familiarisation = "Familiarisation"
    case consolidation = "Consolidation"
    case mastered = "Mastered"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .new: return "New"
        case .relearning: return "Relearn"
        case .familiarisation: return "Familiar"
        case .consolidation: return "Consolid."
        case .mastered: return "Mastered"
        }
    }

    var color: Color {
        switch self {
        case .new: return Color.secondary.opacity(0.45)
        case .relearning: return Color.red.opacity(0.75)
        case .familiarisation: return Color.orange
        case .consolidation: return Color.blue
        case .mastered: return Color.green
        }
    }
}

struct VerbStrip: Hashable {
    let praesens: String
    let perfekt: String
    let praeteritum: String

    var formatted: String {
        "\(praesens) · \(perfekt) · \(praeteritum)"
    }
}

struct VerbFormPromptData: Hashable {
    let tense: String          // Präsens / Perfekt / Präteritum
    let person: String         // ich / du / er/sie/es / wir / ihr / sie/Sie
    let expectedForm: String   // form without subject, e.g. "hat beeinflusst" or "schwieg"
    let acceptedWithSubject: [String] // e.g. "er hat beeinflusst"
}

struct ClozeData: Hashable {
    let sentenceWithBlank: String // e.g. "Er ___ dazu."
    let blankAnswer: String       // e.g. "schweigt"
}

struct Card: Identifiable, Hashable {
    let id: UUID
    var serverId: Int? = nil
    let language: LanguageCode
    var deckId: UUID
    let dictionaryForm: String
    let recallForm: String?
    let kind: CardKind
    let translation: String      // Native language (Russian)
    let sense: String            // Precise native sense (Russian)
    let usageContext: String     // Short situation without revealing answer (Russian)
    let example: String          // Natural target-language sentence
    let pronunciation: String
    let government: String?      // e.g. "Akk (no preposition)" or "an + Akk"
    let article: String?         // German nouns: der / die / das
    let singularBare: String?
    let pluralFull: String?
    let isPluralRecall: Bool
    let verbStrip: VerbStrip?
    let verbForms: [VerbFormPromptData]
    let cloze: ClozeData?
    let phraseType: PhraseType?
    let acceptedAliases: [String]
    let demoSynonyms: [String: SynonymHint] // Prototype AI grader mock
    let demoTypoHint: TypoHint?

    // Mutable progress state
    var status: CardStatus
    var stage: LearningStage
    var streak: Int
    var lapses: Int
    var ease: Double
    var intervalDays: Double
    var isDue: Bool

    var visibleForm: String {
        recallForm ?? dictionaryForm
    }

    var cleanSpeechQuery: String {
        var cleaned = visibleForm
        for token in [" Akk", " Dat", " Gen", " Nom", "..."] {
            cleaned = cleaned.replacingOccurrences(of: token, with: "")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var requiredShapeInstruction: String {
        if isPluralRecall {
            return "Type in the plural"
        }
        switch kind {
        case .noun:
            return article != nil ? "Noun, tap its article" : "Target word"
        case .verb:
            return visibleForm.hasPrefix("sich ") ? "Include reflexive pronoun" : "Infinitive"
        case .verbWithGovernment:
            if let gov = government, gov.lowercased().contains("no preposition") {
                return "With object in the right case (no preposition)"
            }
            return "With preposition and case"
        case .phrase:
            return "As a whole phrase"
        case .other:
            return "Target expression"
        }
    }
}

struct SynonymHint: Hashable {
    let explanation: String
    let contrastPair: ContrastScript
}

struct TypoHint: Hashable {
    let triggerInput: String
    let note: String
}

// MARK: - Exercises & Grading

enum SessionMode: String, Identifiable {
    case practice = "Practice"
    case reminder = "Review 5 words"
    case quick = "Quick 5m"
    case context = "Context"
    case contrast = "Contrast"

    var id: String { rawValue }

    var affectsSchedule: Bool {
        switch self {
        case .practice, .reminder: return true
        case .quick: return true // Only for new & due cards
        case .context, .contrast: return false
        }
    }
}

enum ExerciseType: String {
    case recognitionTargetToNative = "Recognition"
    case recognitionNativeToTarget = "Reverse Recognition"
    case recall = "Recall"
    case cloze = "Cloze"
    case phraseCloze = "Phrase Cloze"
    case nounArticle = "Noun Article"
    case nounPlural = "Noun Plural"
    case verbForm = "Verb Form"
    case government = "Government"

    var isChoice: Bool {
        switch self {
        case .recognitionTargetToNative, .recognitionNativeToTarget, .nounArticle, .government:
            return true
        case .recall, .cloze, .phraseCloze, .nounPlural, .verbForm:
            return false
        }
    }
}

struct Exercise: Identifiable, Hashable {
    let id: UUID
    let card: Card
    let type: ExerciseType
    let promptTitle: String
    let promptMain: String
    let situationHint: String?
    let shapeHint: String?
    let grammarMetaPrimary: String?   // e.g. "Perfekt" or "Singular → Plural" or "No preposition"
    let grammarMetaSecondary: String? // e.g. "er/sie/es" or bare noun
    let answerLanguage: LanguageCode
    let options: [String]
    let expectedAnswer: String
    let acceptedExactForms: [String]
}

enum VerdictStatus: String {
    case correct = "Correct"
    case fits = "Fits"
    case almostCorrect = "Almost correct"
    case notQuite = "Not quite"
    case skipped = "Skipped without a grade"
    case ungraded = "Could not grade confidently"

    var requiresExplicitNext: Bool {
        self == .fits || self == .ungraded
    }

    var color: Color {
        switch self {
        case .correct: return .green
        case .fits: return .teal
        case .almostCorrect: return .orange
        case .notQuite: return .red
        case .skipped: return .secondary
        case .ungraded: return .indigo
        }
    }

    var systemImage: String {
        switch self {
        case .correct: return "checkmark.circle.fill"
        case .fits: return "sparkles"
        case .almostCorrect: return "exclamationmark.circle.fill"
        case .notQuite: return "xmark.circle.fill"
        case .skipped: return "forward.circle.fill"
        case .ungraded: return "questionmark.circle.fill"
        }
    }
}

struct ExerciseResult: Identifiable {
    let id = UUID()
    let clientEventId: String
    let exercise: Exercise
    let status: VerdictStatus
    let learnerAnswer: String
    let correctedAnswer: String
    let explanation: String?
    let scheduleNote: String?
    let comparisonExpression: String?
    let contrastScript: ContrastScript?
    let countedAsAssessed: Bool
    let countedAsCorrect: Bool
    let gradedLocally: Bool
}

// MARK: - Contrast & Context Practice

enum ContrastChoice: String, CaseIterable, Identifiable {
    case onlyFirst
    case onlySecond
    case bothFit

    var id: String { rawValue }
}

struct ContrastLesson: Hashable {
    let firstExpression: String
    let secondExpression: String
    let firstSummary: String
    let secondSummary: String
    let firstExample: String
    let secondExample: String
}

struct ContrastQuestion: Identifiable, Hashable {
    let id: UUID
    let focusDimension: String // Meaning / Grammar / Register
    let situation: String
    let sentenceWithGap: String
    let correctChoice: ContrastChoice
    let firstReason: String
    let secondReason: String
    let fullExamples: [String]
}

struct ContrastScript: Hashable {
    let language: LanguageCode
    let lesson: ContrastLesson
    let questions: [ContrastQuestion]
}

struct ContextExercise: Identifiable, Hashable {
    let id: UUID
    let language: LanguageCode
    let sourceCard: Card
    let settingTag: String
    let situation: String
    let task: String
    let referenceAnswer: String
    let naturalNote: String
}

// MARK: - Tutor & Card Proposals

struct ProposedCardItem: Identifiable, Hashable {
    let id: UUID
    let dictionaryForm: String
    let kind: CardKind
    let translation: String
    let sense: String
    let usageContext: String
    let government: String?
    let example: String
    let pronunciation: String
    let warning: String?
    let alreadyExists: Bool
}

enum ProposalResolution: String {
    case pending
    case added
    case rejected
}

struct CardProposal: Identifiable {
    let id: UUID
    let language: LanguageCode
    let targetDeckName: String
    let items: [ProposedCardItem]
    var resolution: ProposalResolution
    var outcomeSummary: String?
    var serverId: String? = nil // nil = demo proposal
    var isResolving: Bool = false
}

struct TutorMessage: Identifiable {
    let id: UUID
    let language: LanguageCode
    let isLearner: Bool
    let text: String
    let timestamp: Date
    let contextTag: String?
    var proposal: CardProposal?
}

// MARK: - Reports & Reminders

enum ReportCategory: String, CaseIterable, Identifiable {
    case cardError = "Error in the card"
    case unclearQuestion = "Unclear question"
    case disagreeGrade = "I disagree with the grade"
    case gradingAuto = "Grading (auto-opened)"

    var id: String { rawValue }

    var removesCardFromTraining: Bool {
        self == .cardError
    }

    var shortBadge: String {
        switch self {
        case .cardError: return "Card"
        case .unclearQuestion: return "Question"
        case .disagreeGrade: return "Disagree"
        case .gradingAuto: return "Grading"
        }
    }

    static var learnerChoices: [ReportCategory] {
        [.cardError, .unclearQuestion, .disagreeGrade]
    }
}

struct ProblemReport: Identifiable {
    let id: UUID
    let language: LanguageCode
    let cardForm: String
    let category: ReportCategory
    var comment: String?
    let createdAt: Date
    let removedFromTraining: Bool
}

enum ReminderMode: String, CaseIterable, Identifiable {
    case smart = "Smart"
    case off = "Off"

    var id: String { rawValue }
}

enum Weekday: Int, CaseIterable, Identifiable {
    case mon = 1, tue, wed, thu, fri, sat, sun
    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .mon: return "Mon"
        case .tue: return "Tue"
        case .wed: return "Wed"
        case .thu: return "Thu"
        case .fri: return "Fri"
        case .sat: return "Sat"
        case .sun: return "Sun"
        }
    }
}

struct PlannedReminder: Identifiable {
    let id = UUID()
    let timeLabel: String
    let dayLabel: String
    let previewText: String
    let languageHint: LanguageCode
}

struct ReminderSettings: Equatable {
    var mode: ReminderMode = .smart
    var activeDays: Set<Weekday> = Set(Weekday.allCases)
    var startHour: Int = 9
    var startMinute: Int = 0
    var endHour: Int = 21
    var endMinute: Int = 0
    var gapHours: Int = 3
    var timeZoneName: String = "Europe/Berlin"

    var windowHours: Int {
        let start = startHour * 60 + startMinute
        let end = endHour * 60 + endMinute
        let diff = end > start ? (end - start) : (24 * 60 - start + end)
        return max(1, Int(ceil(Double(diff) / 60.0)))
    }

    var dailyMax: Int {
        min(6, max(1, Int(ceil(Double(windowHours) / Double(max(1, gapHours))))))
    }

    var windowFormatted: String {
        String(format: "%02d:%02d–%02d:%02d", startHour, startMinute, endHour, endMinute)
    }

    var frequencyLabel: String {
        gapHours == 24 ? "Once a day" : "Every \(gapHours) hours"
    }
}

// MARK: - Statistics

struct DailyActivityPoint: Identifiable {
    let id = UUID()
    let dayLabel: String
    let reviews: Int
    let distinctCards: Int
}

// MARK: - Prototype State Simulator

struct PrototypeSimulatorConfig {
    var aiUnavailable: Bool = false
    var forceGraderDisagreement: Bool = false
    var forceNothingDue: Bool = false
    var fastQuickTimer: Bool = false // 15s instead of 5:00 to test expiry quickly
}
