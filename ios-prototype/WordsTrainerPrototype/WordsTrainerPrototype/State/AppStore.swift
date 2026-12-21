import Foundation
import SwiftUI

// MARK: - Active Session Models

struct SessionSummary: Identifiable {
    let id = UUID()
    let mode: SessionMode
    let language: LanguageCode
    let assessedCount: Int
    let correctCount: Int
    let completedCount: Int
    let closingMessage: String?
}

struct ContextResult: Identifiable {
    let id = UUID()
    let exercise: ContextExercise
    let learnerAnswer: String
    let isAccepted: Bool
    let feedback: String
}

struct ActiveSessionState {
    let id = UUID()
    let mode: SessionMode
    let language: LanguageCode
    let deckId: UUID? // nil = All active decks

    // Standard / Reminder / Quick
    var currentExercise: Exercise?
    var currentResult: ExerciseResult?
    var isCheckingAnswer: Bool = false
    var duplicateSubmitNotice: String? = nil
    var gradingFailedAwaitingRetry: Bool = false
    var pendingFailedAnswer: String = ""

    // Tracking & Rules
    var assessedCount: Int = 0
    var correctCount: Int = 0
    var completedCount: Int = 0
    var exercisesIssuedCount: Int = 0
    var excludedCardIdsThisSession: Set<UUID> = []
    var seenCountsThisSession: [UUID: Int] = [:]
    var lastExerciseType: ExerciseType? = nil
    var exerciseTypeCountsThisSession: [ExerciseType: Int] = [:]
    var quickAlternateNativeToTarget: Bool = false
    var quickRemainingSeconds: Int = 300
    var quickTimeExpired: Bool = false

    // Contrast
    var contrastScript: ContrastScript?
    var contrastShowingLesson: Bool = true
    var contrastIndex: Int = 0
    var contrastSelectedChoice: ContrastChoice? = nil

    // Context
    var isGeneratingContext: Bool = false
    var currentContextExercise: ContextExercise? = nil
    var currentContextResult: ContextResult? = nil
    var contextIndex: Int = 0
    var contextUnavailableMessage: String? = nil
}

// MARK: - Central Store

@Observable
final class AppStore {
    // Active language & deck selection per language
    var activeLanguage: LanguageCode = .de
    var selectedDeckIdByLanguage: [LanguageCode: UUID?] = [
        .de: nil,
        .en: nil,
        .es: nil
    ]

    // Core data
    var decks: [Deck]
    var cards: [Card]
    var contextBank: [LanguageCode: [ContextExercise]]
    var tutorThreads: [LanguageCode: [TutorMessage]]
    var reports: [ProblemReport]
    // Lock Screen quiz (AppStore+Quiz.swift)
    var quizSettings = QuizSettings.load()
    var quizNotificationsAllowed = true
    var nextQuizDates: [Date] = []
    var quizQuestion: QuizQuestion?
    @ObservationIgnored var quizRefresh: Task<Void, Never>?
    /// The server no longer accepts this device's token.
    private(set) var accessRevoked = false
    var weeklyActivityByLanguage: [LanguageCode: [DailyActivityPoint]]

    // Live Session & Modals
    var activeSession: ActiveSessionState?
    var latestSummary: SessionSummary?
    var explainSheetResult: ExerciseResult?
    var speechSheetQuery: (word: String, language: LanguageCode)?
    var reportSheetExercise: ExerciseResult?
    var showReminderPushBanner: Bool = false
    var toastMessage: String?

    // Prototype simulator config
    var simConfig = PrototypeSimulatorConfig()
    var preferClozeCardIds: Set<UUID> = []

    // Server & Offline Sync State
    var connectionConfig: ServerConnectionConfig
    var outbox: OfflineOutbox
    var isSyncing: Bool = false
    var lastSyncedAt: Date? = nil
    var lastSyncError: String? = nil
    var learnerName: String? = nil
    var serverAIGradingAvailable: Bool = false
    var serverTutorAvailable: Bool = true
    var tutorReplyingLanguages: Set<LanguageCode> = []
    private var explainedEventIds: Set<String> = []
    var serverStatsOverall: StatsSnapshotDTO? = nil
    var serverStatsByDeck: [UUID: StatsSnapshotDTO] = [:]

    private let cacheStore = LocalCacheStore()
    private let apiClient = APIClient()
    private var reportOutboxIdByLocalId: [UUID: String] = [:]

    // Quick timer task
    private var quickTimerTask: Task<Void, Never>?
    private var todayReviewsDeltaByLanguage: [LanguageCode: Int] = [.de: 8, .en: 6, .es: 5]
    private var todayDistinctByLanguage: [LanguageCode: Int] = [.de: 7, .en: 5, .es: 4]

    init() {
        let loadedConfig = cacheStore.loadConfig()
        let loadedOutbox = cacheStore.loadOutbox()
        self.connectionConfig = loadedConfig
        self.outbox = loadedOutbox

        let initialDecks = MockData.makeDecks()
        let initialCards = MockData.makeCards()
        self.decks = initialDecks
        self.cards = initialCards
        self.contextBank = MockData.makeContextExercises(for: initialCards)
        self.tutorThreads = MockData.makeTutorMessages()
        self.reports = MockData.makeInitialReports()
        self.weeklyActivityByLanguage = [
            .de: MockData.makeWeeklyActivity(for: .de),
            .en: MockData.makeWeeklyActivity(for: .en),
            .es: MockData.makeWeeklyActivity(for: .es)
        ]

        // Zero-wait startup: hydrate immediately from cached B1.1 / server snapshot on disk
        if loadedConfig.useServerBackend {
            self.tutorThreads = [:]
            if let cached = cacheStore.loadBootstrapCache() {
                self.lastSyncedAt = cached.cachedAt
                applyBootstrap(cached.payload, autoSelectPreferredDeck: true)
            }
            if loadedConfig.isConfigured {
                Task { @MainActor in
                    await self.syncWithServer()
                }
            }
        }
    }

    // MARK: - Language & Deck Scopes

    var selectedDeckId: UUID? {
        get { selectedDeckIdByLanguage[activeLanguage] ?? nil }
        set { selectedDeckIdByLanguage[activeLanguage] = newValue }
    }

    var activeDeckName: String {
        guard let deckId = selectedDeckId,
              let deck = decks.first(where: { $0.id == deckId }) else {
            return "All active decks"
        }
        return deck.name
    }

    func activeDecks(for language: LanguageCode) -> [Deck] {
        decks.filter { $0.language == language && !$0.isArchive }
    }

    func archiveDeck(for language: LanguageCode) -> Deck? {
        decks.first { $0.language == language && $0.isArchive }
    }

    func cards(for language: LanguageCode, deckId: UUID? = nil, activeOnly: Bool = true) -> [Card] {
        cards.filter { card in
            card.language == language &&
            (!activeOnly || card.status == .active) &&
            (deckId == nil || card.deckId == deckId)
        }
    }

    func dueCount(for language: LanguageCode, deckId: UUID? = nil) -> Int {
        if simConfig.forceNothingDue { return 0 }
        return cards(for: language, deckId: deckId).filter { $0.isDue }.count
    }

    func newCount(for language: LanguageCode, deckId: UUID? = nil) -> Int {
        if simConfig.forceNothingDue { return 0 }
        return cards(for: language, deckId: deckId).filter { $0.stage == .new }.count
    }

    func eligiblePracticeCount(for language: LanguageCode, deckId: UUID? = nil) -> Int {
        if simConfig.forceNothingDue { return 0 }
        return cards(for: language, deckId: deckId).filter { $0.isDue || $0.stage == .new }.count
    }

    func stageDistribution(for language: LanguageCode, deckId: UUID? = nil) -> [(LearningStage, Int)] {
        let scoped = cards(for: language, deckId: deckId, activeOnly: true)
        return LearningStage.allCases.map { stage in
            (stage, scoped.filter { $0.stage == stage }.count)
        }
    }

    func needsFixCount(for language: LanguageCode) -> Int {
        cards.filter { $0.language == language && $0.status == .needsFix }.count
    }

    func archivedCount(for language: LanguageCode) -> Int {
        cards.filter { $0.language == language && $0.status == .archived }.count
    }

    func todayStats(for language: LanguageCode) -> (reviews: Int, distinct: Int) {
        (todayReviewsDeltaByLanguage[language] ?? 0, todayDistinctByLanguage[language] ?? 0)
    }

    func switchLanguage(to language: LanguageCode) {
        guard language != activeLanguage else { return }
        Haptics.light()
        withAnimation(.snappy(duration: 0.25)) {
            activeLanguage = language
        }
    }

    // MARK: - Starting Sessions

    func startPractice(language: LanguageCode? = nil, deckId: UUID?? = nil) {
        let lang = language ?? activeLanguage
        let scope = deckId ?? selectedDeckIdByLanguage[lang] ?? nil
        cancelQuickTimer()
        latestSummary = nil

        var session = ActiveSessionState(mode: .practice, language: lang, deckId: scope)
        if let first = pickNextExercise(for: &session) {
            session.currentExercise = first
            activeSession = session
        } else {
            activeSession = nil
            latestSummary = SessionSummary(
                mode: .practice,
                language: lang,
                assessedCount: 0,
                correctCount: 0,
                completedCount: 0,
                closingMessage: "Nothing more to review right now."
            )
        }
    }

    func startReminderReview(language: LanguageCode? = nil) {
        let lang = language ?? activeLanguage
        showReminderPushBanner = false
        cancelQuickTimer()
        latestSummary = nil

        var session = ActiveSessionState(mode: .reminder, language: lang, deckId: nil)
        if let first = pickNextExercise(for: &session) {
            session.currentExercise = first
            activeSession = session
        } else {
            latestSummary = SessionSummary(
                mode: .reminder,
                language: lang,
                assessedCount: 0,
                correctCount: 0,
                completedCount: 0,
                closingMessage: "Nothing due right now."
            )
        }
    }

    func startQuickSession() {
        let lang = activeLanguage
        let scope = selectedDeckId
        cancelQuickTimer()
        latestSummary = nil

        var session = ActiveSessionState(mode: .quick, language: lang, deckId: scope)
        session.quickRemainingSeconds = simConfig.fastQuickTimer ? 15 : 300
        if let first = pickNextExercise(for: &session) {
            session.currentExercise = first
            activeSession = session
            startQuickCountdown(sessionId: session.id)
        } else {
            showToast("Add active cards to start a Quick session.")
        }
    }

    func startContextPractice() {
        let lang = activeLanguage
        let scope = selectedDeckId
        cancelQuickTimer()
        latestSummary = nil

        var session = ActiveSessionState(mode: .context, language: lang, deckId: scope)
        if simConfig.aiUnavailable {
            session.contextUnavailableMessage = "AI is currently unavailable or over your monthly budget. Core Practice and Quick training still work normally."
            activeSession = session
            return
        }

        session.isGeneratingContext = true
        activeSession = session
        generateNextContextExercise(sessionId: session.id)
    }

    func startContrast(script: ContrastScript) {
        cancelQuickTimer()
        latestSummary = nil

        if simConfig.aiUnavailable {
            showToast("Contrast practice requires AI. Core Practice and Quick still work.")
            return
        }

        var session = ActiveSessionState(mode: .contrast, language: script.language, deckId: nil)
        session.contrastScript = script
        session.contrastShowingLesson = true
        session.contrastIndex = 0
        activeSession = session
    }

    func startManualContrast(firstWord: String, secondWord: String) {
        let trimmedFirst = firstWord.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecond = secondWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedFirst.isEmpty, !trimmedSecond.isEmpty else { return }

        if activeLanguage == .de && (trimmedFirst.lowercased().contains("zug") || trimmedSecond.lowercased().contains("verf")) {
            startContrast(script: MockData.deZugaenglichContrast)
            return
        }
        if activeLanguage == .en && (trimmedFirst.lowercased().contains("mitig") || trimmedSecond.lowercased().contains("reduc")) {
            startContrast(script: MockData.enMitigateContrast)
            return
        }
        if activeLanguage == .es && (trimmedFirst.lowercased().contains("entend") || trimmedSecond.lowercased().contains("comprend")) {
            startContrast(script: MockData.esEntenderContrast)
            return
        }

        // Dynamic prototype contrast script for any pair
        let script = ContrastScript(
            language: activeLanguage,
            lesson: ContrastLesson(
                firstExpression: trimmedFirst,
                secondExpression: trimmedSecond,
                firstSummary: "Often chosen for a more specific or precise register in context.",
                secondSummary: "Often preferred in broader everyday situations.",
                firstExample: "Example with \(trimmedFirst) in natural context.",
                secondExample: "Example with \(trimmedSecond) in natural context."
            ),
            questions: [
                ContrastQuestion(
                    id: UUID(),
                    focusDimension: "Meaning",
                    situation: "A focused context calling specifically for the nuance of «\(trimmedFirst)».",
                    sentenceWithGap: "In this specific situation, ___ fits best.",
                    correctChoice: .onlyFirst,
                    firstReason: "«\(trimmedFirst)» carries the exact nuance required here.",
                    secondReason: "«\(trimmedSecond)» is slightly too broad for this slot.",
                    fullExamples: ["In this specific situation, \(trimmedFirst) fits best."]
                ),
                ContrastQuestion(
                    id: UUID(),
                    focusDimension: "Register",
                    situation: "A casual everyday sentence where «\(trimmedSecond)» sounds more natural.",
                    sentenceWithGap: "In casual conversation, people usually say ___.",
                    correctChoice: .onlySecond,
                    firstReason: "«\(trimmedFirst)» feels unnecessarily formal here.",
                    secondReason: "«\(trimmedSecond)» is the natural everyday choice.",
                    fullExamples: ["In casual conversation, people usually say \(trimmedSecond)."]
                ),
                ContrastQuestion(
                    id: UUID(),
                    focusDimension: "Interchangeable",
                    situation: "A neutral context where either word works cleanly without changing meaning.",
                    sentenceWithGap: "Here, either expression works cleanly: ___.",
                    correctChoice: .bothFit,
                    firstReason: "«\(trimmedFirst)» is completely natural here.",
                    secondReason: "«\(trimmedSecond)» is equally valid in this context.",
                    fullExamples: [
                        "Here, «\(trimmedFirst)» works cleanly.",
                        "Here, «\(trimmedSecond)» works cleanly."
                    ]
                )
            ]
        )
        startContrast(script: script)
    }

    func stopCurrentSession(closingMessage: String? = nil) {
        cancelQuickTimer()
        guard let session = activeSession else { return }
        let summary = SessionSummary(
            mode: session.mode,
            language: session.language,
            assessedCount: session.assessedCount,
            correctCount: session.correctCount,
            completedCount: session.completedCount,
            closingMessage: closingMessage
        )
        activeSession = nil
        if connectionConfig.isConfigured {
            Task { @MainActor in
                await self.syncWithServer()
            }
        }
        // Allow the fullScreenCover dismissal to complete before presenting the summary sheet.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if self.activeSession == nil {
                self.latestSummary = summary
            }
        }
    }

    // MARK: - Exercise Selection & Generation (Spec 5.1 & 5.2)

    private func pickNextExercise(for session: inout ActiveSessionState) -> Exercise? {
        let allActiveInScope = cards(for: session.language, deckId: session.deckId, activeOnly: true)
            .filter { !session.excludedCardIdsThisSession.contains($0.id) }

        switch session.mode {
        case .practice:
            if simConfig.forceNothingDue { return nil }
            let dueCards = allActiveInScope.filter { $0.isDue }
            let newCards = allActiveInScope.filter { $0.stage == .new }

            let nextIndex = session.exercisesIssuedCount + 1
            let preferNew = (nextIndex % 4 == 0)

            let chosenCard: Card?
            if preferNew, let card = pickBestCardForVariety(from: newCards, in: session) {
                chosenCard = card
            } else if let card = pickBestCardForVariety(from: dueCards, in: session) {
                chosenCard = card
            } else if let card = pickBestCardForVariety(from: newCards, in: session) {
                chosenCard = card
            } else {
                chosenCard = nil
            }

            guard let card = chosenCard else { return nil }
            session.exercisesIssuedCount += 1
            session.seenCountsThisSession[card.id, default: 0] += 1
            let exercise = buildExercise(for: card, mode: .practice, session: session)
            session.lastExerciseType = exercise.type
            session.exerciseTypeCountsThisSession[exercise.type, default: 0] += 1
            return exercise

        case .reminder:
            if simConfig.forceNothingDue || session.exercisesIssuedCount >= 5 { return nil }
            let dueCards = allActiveInScope.filter { $0.isDue }
            guard let card = pickBestCardForVariety(from: dueCards, in: session) else { return nil }
            session.exercisesIssuedCount += 1
            session.seenCountsThisSession[card.id, default: 0] += 1
            let exercise = buildExercise(for: card, mode: .reminder, session: session)
            session.lastExerciseType = exercise.type
            session.exerciseTypeCountsThisSession[exercise.type, default: 0] += 1
            return exercise

        case .quick:
            guard !allActiveInScope.isEmpty else { return nil }
            let ordered = allActiveInScope.sorted { lhs, rhs in
                let lSeen = session.seenCountsThisSession[lhs.id, default: 0]
                let rSeen = session.seenCountsThisSession[rhs.id, default: 0]
                if lSeen != rSeen { return lSeen < rSeen }
                return stageOrder(lhs.stage) < stageOrder(rhs.stage)
            }
            guard let card = ordered.first else { return nil }
            session.exercisesIssuedCount += 1
            session.seenCountsThisSession[card.id, default: 0] += 1
            let ex = buildExercise(for: card, mode: .quick, session: session)
            session.lastExerciseType = ex.type
            session.exerciseTypeCountsThisSession[ex.type, default: 0] += 1
            session.quickAlternateNativeToTarget.toggle()
            return ex

        case .context, .contrast:
            return nil
        }
    }

    private func pickBestCardForVariety(from list: [Card], in session: ActiveSessionState) -> Card? {
        guard !list.isEmpty else { return nil }
        let minSeen = list.map { session.seenCountsThisSession[$0.id, default: 0] }.min() ?? 0
        let leastSeen = list.filter { session.seenCountsThisSession[$0.id, default: 0] == minSeen }

        // Prefer cards whose best available exercise type differs from the previous exercise and has been used least in this session.
        let scored = leastSeen.sorted { lhs, rhs in
            let lType = chooseExerciseType(for: lhs, session: session)
            let rType = chooseExerciseType(for: rhs, session: session)

            let lRepeatsLast = (lType == session.lastExerciseType) ? 1 : 0
            let rRepeatsLast = (rType == session.lastExerciseType) ? 1 : 0
            if lRepeatsLast != rRepeatsLast { return lRepeatsLast < rRepeatsLast }

            let lTypeCount = session.exerciseTypeCountsThisSession[lType, default: 0]
            let rTypeCount = session.exerciseTypeCountsThisSession[rType, default: 0]
            if lTypeCount != rTypeCount { return lTypeCount < rTypeCount }

            // Showcase rich distinct types before falling back to plain recall when tied
            let lRichness = exerciseVarietyPriority(lType)
            let rRichness = exerciseVarietyPriority(rType)
            if lRichness != rRichness { return lRichness < rRichness }

            return lhs.intervalDays < rhs.intervalDays
        }
        return scored.first
    }

    private func exerciseVarietyPriority(_ type: ExerciseType) -> Int {
        switch type {
        case .recall: return 0 // Keep first card an iconic recall (e.g. zugänglich), then vary immediately!
        case .cloze: return 1
        case .verbForm: return 2
        case .nounArticle: return 3
        case .phraseCloze: return 4
        case .nounPlural: return 5
        case .government: return 6
        case .recognitionTargetToNative: return 7
        case .recognitionNativeToTarget: return 8
        }
    }

    private func candidateExerciseTypes(for card: Card) -> [ExerciseType] {
        switch card.stage {
        case .new, .relearning:
            return [.recognitionTargetToNative]

        case .familiarisation:
            return [.recall]

        case .consolidation:
            var types: [ExerciseType] = []
            if card.kind == .phrase {
                if card.cloze != nil { types.append(.phraseCloze) }
                types.append(.recall)
            } else {
                if card.cloze != nil && card.kind != .noun { types.append(.cloze) }
                if card.language.isReferenceGrammarPack && !card.verbForms.isEmpty { types.append(.verbForm) }
                types.append(.recall)
            }
            return types

        case .mastered:
            var types: [ExerciseType] = []
            if card.kind == .phrase {
                if card.cloze != nil { types.append(.phraseCloze) }
                types.append(.recall)
            } else {
                if card.cloze != nil && card.kind != .noun { types.append(.cloze) }
                if card.language.isReferenceGrammarPack {
                    if card.kind == .noun && !card.isPluralRecall {
                        if card.article != nil && card.singularBare != nil { types.append(.nounArticle) }
                        if card.pluralFull != nil { types.append(.nounPlural) }
                    }
                    if !card.verbForms.isEmpty { types.append(.verbForm) }
                    if card.kind == .verbWithGovernment && card.government != nil { types.append(.government) }
                }
                types.append(.recall)
            }
            return types
        }
    }

    private func chooseExerciseType(for card: Card, session: ActiveSessionState) -> ExerciseType {
        let candidates = candidateExerciseTypes(for: card)
        guard !candidates.isEmpty else { return .recall }

        // Spec 5.2: After an accepted alternative, next review prefers a cloze.
        if preferClozeCardIds.contains(card.id) {
            if candidates.contains(.cloze) { return .cloze }
            if candidates.contains(.phraseCloze) { return .phraseCloze }
        }

        // Avoid repeating the exact same exercise type twice in a row when another valid type exists
        let nonRepeating = candidates.filter { $0 != session.lastExerciseType }
        let pool = nonRepeating.isEmpty ? candidates : nonRepeating

        // Pick the least-used exercise type in this session; if tied, prefer non-recall on advanced stages
        return pool.sorted { lhs, rhs in
            let lUsed = session.exerciseTypeCountsThisSession[lhs, default: 0]
            let rUsed = session.exerciseTypeCountsThisSession[rhs, default: 0]
            if lUsed != rUsed { return lUsed < rUsed }
            let lIsRecall = lhs == .recall ? 1 : 0
            let rIsRecall = rhs == .recall ? 1 : 0
            if lIsRecall != rIsRecall { return lIsRecall < rIsRecall }
            return exerciseVarietyPriority(lhs) < exerciseVarietyPriority(rhs)
        }.first ?? .recall
    }

    private func stageOrder(_ stage: LearningStage) -> Int {
        switch stage {
        case .new: return 0
        case .relearning: return 1
        case .familiarisation: return 2
        case .consolidation: return 3
        case .mastered: return 4
        }
    }

    private func buildExercise(for card: Card, mode: SessionMode, session: ActiveSessionState) -> Exercise {
        let sameLanguageCards = cards(for: card.language, activeOnly: false).filter { $0.id != card.id }

        // Quick mode: strictly choice, alternating directions
        if mode == .quick {
            if session.quickAlternateNativeToTarget {
                let distractors = sameLanguageCards.prefix(3).map { $0.visibleForm }
                let options = ([card.visibleForm] + distractors).shuffled()
                return Exercise(
                    id: UUID(),
                    card: card,
                    type: .recognitionNativeToTarget,
                    promptTitle: "How do you say in \(card.language.displayName)?",
                    promptMain: card.translation,
                    situationHint: nil,
                    shapeHint: nil,
                    grammarMetaPrimary: "RU → \(card.language.shortCode)",
                    grammarMetaSecondary: nil,
                    answerLanguage: card.language,
                    options: options,
                    expectedAnswer: card.visibleForm,
                    acceptedExactForms: [card.visibleForm]
                )
            } else {
                let distractors = sameLanguageCards.prefix(3).map { $0.translation }
                let options = ([card.translation] + distractors).shuffled()
                return Exercise(
                    id: UUID(),
                    card: card,
                    type: .recognitionTargetToNative,
                    promptTitle: "What does this mean?",
                    promptMain: card.visibleForm,
                    situationHint: nil,
                    shapeHint: nil,
                    grammarMetaPrimary: "\(card.language.shortCode) → RU",
                    grammarMetaSecondary: nil,
                    answerLanguage: card.language,
                    options: options,
                    expectedAnswer: card.translation,
                    acceptedExactForms: [card.translation]
                )
            }
        }

        let chosenType = chooseExerciseType(for: card, session: session)

        switch chosenType {
        case .recognitionTargetToNative:
            let sameKind = sameLanguageCards.filter { $0.kind == card.kind }
            let pool = sameKind.count >= 3 ? sameKind : sameLanguageCards
            let distractors = pool.prefix(3).map { $0.translation }
            let options = ([card.translation] + distractors).shuffled()
            return Exercise(
                id: UUID(),
                card: card,
                type: .recognitionTargetToNative,
                promptTitle: "What does this mean?",
                promptMain: card.visibleForm,
                situationHint: nil,
                shapeHint: nil,
                grammarMetaPrimary: "\(card.language.shortCode) → RU",
                grammarMetaSecondary: nil,
                answerLanguage: card.language,
                options: options,
                expectedAnswer: card.translation,
                acceptedExactForms: [card.translation]
            )

        case .recognitionNativeToTarget:
            let distractors = sameLanguageCards.prefix(3).map { $0.visibleForm }
            let options = ([card.visibleForm] + distractors).shuffled()
            return Exercise(
                id: UUID(),
                card: card,
                type: .recognitionNativeToTarget,
                promptTitle: "How do you say in \(card.language.displayName)?",
                promptMain: card.translation,
                situationHint: nil,
                shapeHint: nil,
                grammarMetaPrimary: "RU → \(card.language.shortCode)",
                grammarMetaSecondary: nil,
                answerLanguage: card.language,
                options: options,
                expectedAnswer: card.visibleForm,
                acceptedExactForms: [card.visibleForm]
            )

        case .cloze:
            let cloze = card.cloze!
            return Exercise(
                id: UUID(),
                card: card,
                type: .cloze,
                promptTitle: "Fill the gap in \(card.language.displayName)",
                promptMain: cloze.sentenceWithBlank,
                situationHint: card.usageContext.isEmpty ? card.sense : "\(card.sense) · \(card.usageContext)",
                shapeHint: "Missing word in context",
                grammarMetaPrimary: card.sense,
                grammarMetaSecondary: nil,
                answerLanguage: card.language,
                options: [],
                expectedAnswer: cloze.blankAnswer,
                acceptedExactForms: [cloze.blankAnswer]
            )

        case .phraseCloze:
            let cloze = card.cloze!
            return Exercise(
                id: UUID(),
                card: card,
                type: .phraseCloze,
                promptTitle: "Complete the phrase in \(card.language.displayName)",
                promptMain: cloze.sentenceWithBlank,
                situationHint: card.usageContext.isEmpty ? card.sense : "\(card.sense) · \(card.usageContext)",
                shapeHint: "As a whole phrase",
                grammarMetaPrimary: card.sense,
                grammarMetaSecondary: nil,
                answerLanguage: card.language,
                options: [],
                expectedAnswer: cloze.blankAnswer,
                acceptedExactForms: [cloze.blankAnswer, card.visibleForm] + card.acceptedAliases
            )

        case .nounArticle:
            let bare = card.singularBare ?? card.visibleForm
            let options = ["der \(bare)", "die \(bare)", "das \(bare)"]
            let expected = "\(card.article ?? "der") \(bare)"
            return Exercise(
                id: UUID(),
                card: card,
                type: .nounArticle,
                promptTitle: "Choose the correct full form",
                promptMain: bare,
                situationHint: card.translation,
                shapeHint: "der / die / das + noun",
                grammarMetaPrimary: "Article",
                grammarMetaSecondary: card.translation,
                answerLanguage: card.language,
                options: options,
                expectedAnswer: expected,
                acceptedExactForms: [expected]
            )

        case .nounPlural:
            let plural = card.pluralFull ?? card.visibleForm
            return Exercise(
                id: UUID(),
                card: card,
                type: .nounPlural,
                promptTitle: "What is the plural form?",
                promptMain: card.visibleForm,
                situationHint: card.translation,
                shapeHint: "Plural · «die» is added for you",
                grammarMetaPrimary: "Singular → Plural",
                grammarMetaSecondary: card.translation,
                answerLanguage: card.language,
                options: [],
                expectedAnswer: plural,
                acceptedExactForms: [plural]
            )

        case .verbForm:
            let idx = session.exercisesIssuedCount % max(1, card.verbForms.count)
            let formPrompt = card.verbForms[idx]
            return Exercise(
                id: UUID(),
                card: card,
                type: .verbForm,
                promptTitle: "Conjugate in \(card.language.displayName)",
                promptMain: card.visibleForm,
                situationHint: card.sense,
                shapeHint: "Verb form (with or without subject)",
                grammarMetaPrimary: formPrompt.tense,
                grammarMetaSecondary: formPrompt.person,
                answerLanguage: card.language,
                options: [],
                expectedAnswer: formPrompt.expectedForm,
                acceptedExactForms: [formPrompt.expectedForm] + formPrompt.acceptedWithSubject
            )

        case .government:
            let gov = card.government ?? "Akk"
            let verbHead = card.visibleForm.components(separatedBy: " ").first ?? card.visibleForm
            let isDirect = gov.lowercased().contains("no preposition")
            if isDirect {
                let expectedCase = gov.components(separatedBy: " ").first ?? "Akk"
                let options = ["Akk", "Dat", "Gen", "Nom"]
                return Exercise(
                    id: UUID(),
                    card: card,
                    type: .government,
                    promptTitle: "Which case? (No preposition needed)",
                    promptMain: verbHead,
                    situationHint: card.sense,
                    shapeHint: "Direct object case",
                    grammarMetaPrimary: "Direct government",
                    grammarMetaSecondary: "No preposition",
                    answerLanguage: card.language,
                    options: options,
                    expectedAnswer: expectedCase,
                    acceptedExactForms: [expectedCase]
                )
            } else {
                let options = [gov, "über + Akk", "mit + Dat", "für + Akk"].uniqued().shuffled()
                return Exercise(
                    id: UUID(),
                    card: card,
                    type: .government,
                    promptTitle: "Which preposition and case?",
                    promptMain: verbHead,
                    situationHint: card.sense,
                    shapeHint: "Preposition + case",
                    grammarMetaPrimary: "Government",
                    grammarMetaSecondary: "Preposition + case",
                    answerLanguage: card.language,
                    options: options,
                    expectedAnswer: gov,
                    acceptedExactForms: [gov]
                )
            }

        case .recall:
            return Exercise(
                id: UUID(),
                card: card,
                type: .recall,
                promptTitle: "Say in \(card.language.displayName)",
                promptMain: card.sense,
                situationHint: card.usageContext.isEmpty ? nil : card.usageContext,
                shapeHint: card.requiredShapeInstruction,
                grammarMetaPrimary: nil,
                grammarMetaSecondary: nil,
                answerLanguage: card.language,
                options: [],
                expectedAnswer: card.visibleForm,
                acceptedExactForms: [card.visibleForm] + card.acceptedAliases
            )
        }
    }

    // MARK: - Answering & Fair Grading

    func submitAnswer(_ rawAnswer: String) {
        guard var session = activeSession,
              let exercise = session.currentExercise,
              session.currentResult == nil else {
            return
        }

        if session.mode == .quick && session.quickTimeExpired {
            showToast("Five minutes are up — this answer was not counted.")
            return
        }

        if session.isCheckingAnswer {
            session.duplicateSubmitNotice = "Already being checked…"
            activeSession = session
            return
        }

        let trimmed = rawAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        session.gradingFailedAwaitingRetry = false
        session.duplicateSubmitNotice = nil
        activeSession = session

        // 1. Local exact check
        if isLocalExactMatch(input: trimmed, exercise: exercise) {
            Haptics.success()
            let quality = exercise.type.isChoice ? 4 : 5
            let affects = shouldAffectSchedule(for: exercise.card, mode: session.mode)
            applyScheduleOutcome(for: exercise.card.id, quality: quality, session: &session)
            let result = ExerciseResult(
                clientEventId: "ios-\(UUID().uuidString)",
                exercise: exercise,
                status: .correct,
                learnerAnswer: trimmed,
                correctedAnswer: exercise.expectedAnswer,
                explanation: nil,
                scheduleNote: scheduleBadgeNote(for: exercise.card.id, mode: session.mode, cardWasEligible: exercise.card.isDue || exercise.card.stage == .new),
                comparisonExpression: nil,
                contrastScript: nil,
                countedAsAssessed: true,
                countedAsCorrect: true,
                gradedLocally: true
            )
            enqueueReviewSyncIfNeeded(result: result, quality: affects ? quality : 0, affectsSchedule: affects, gradingSource: "deterministic")
            finalizeResult(result, in: session)
            return
        }

        // 2. Local-only choice exercises (Noun Article, Government) -> Rejected immediately
        if exercise.type == .nounArticle || exercise.type == .government {
            Haptics.error()
            let affects = shouldAffectSchedule(for: exercise.card, mode: session.mode)
            applyScheduleOutcome(for: exercise.card.id, quality: 1, session: &session)
            let result = ExerciseResult(
                clientEventId: "ios-\(UUID().uuidString)",
                exercise: exercise,
                status: .notQuite,
                learnerAnswer: trimmed,
                correctedAnswer: exercise.expectedAnswer,
                explanation: "Expected exact grammar form: \(exercise.expectedAnswer).",
                scheduleNote: "Reset to Relearning · retry in 10 minutes",
                comparisonExpression: nil,
                contrastScript: nil,
                countedAsAssessed: true,
                countedAsCorrect: false,
                gradedLocally: true
            )
            enqueueReviewSyncIfNeeded(result: result, quality: affects ? 1 : 0, affectsSchedule: affects, gradingSource: "deterministic")
            finalizeResult(result, in: session)
            return
        }

        // 3. Needs AI Grader + Independent Verifier
        if simConfig.aiUnavailable {
            Haptics.warning()
            session.gradingFailedAwaitingRetry = true
            session.pendingFailedAnswer = trimmed
            activeSession = session
            return
        }

        session.isCheckingAnswer = true
        let sessionId = session.id
        let exerciseId = exercise.id
        activeSession = session

        // Live server semantic grading when connected to backend
        if connectionConfig.isConfigured, let serverWordId = exercise.card.serverId {
            Task { @MainActor in
                await self.runServerSemanticGrading(
                    sessionId: sessionId,
                    exercise: exercise,
                    serverWordId: serverWordId,
                    answer: trimmed
                )
            }
            return
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(850))
            guard var live = self.activeSession,
                  live.id == sessionId,
                  live.currentExercise?.id == exerciseId,
                  live.currentResult == nil else {
                return
            }

            live.isCheckingAnswer = false
            live.duplicateSubmitNotice = nil

            // Simulated Grader / Verifier Disagreement
            if self.simConfig.forceGraderDisagreement {
                Haptics.warning()
                live.excludedCardIdsThisSession.insert(exercise.card.id)
                let autoReport = ProblemReport(
                    id: UUID(),
                    language: exercise.card.language,
                    cardForm: exercise.card.visibleForm,
                    category: .gradingAuto,
                    comment: "Grader and verifier disagreed on answer «\(trimmed)».",
                    createdAt: Date(),
                    removedFromTraining: false
                )
                self.reports.insert(autoReport, at: 0)

                let result = ExerciseResult(
                    clientEventId: "ios-\(UUID().uuidString)",
                    exercise: exercise,
                    status: .ungraded,
                    learnerAnswer: trimmed,
                    correctedAnswer: exercise.expectedAnswer,
                    explanation: "Skipped without penalty. Your progress and review date are unchanged.",
                    scheduleNote: "No schedule change · grading report opened automatically",
                    comparisonExpression: nil,
                    contrastScript: nil,
                    countedAsAssessed: false,
                    countedAsCorrect: false,
                    gradedLocally: false
                )
                self.finalizeResult(result, in: live)
                return
            }

            // Check scripted demo synonyms -> Fits (Accepted Alternative)
            let normalizedInput = self.normalize(trimmed, language: exercise.answerLanguage)
            if let synonymKey = exercise.card.demoSynonyms.keys.first(where: { self.normalize($0, language: exercise.answerLanguage) == normalizedInput }),
               let synonymHint = exercise.card.demoSynonyms[synonymKey] {
                Haptics.success()
                live.excludedCardIdsThisSession.insert(exercise.card.id)
                self.preferClozeCardIds.insert(exercise.card.id)
                let result = ExerciseResult(
                    clientEventId: "ios-\(UUID().uuidString)",
                    exercise: exercise,
                    status: .fits,
                    learnerAnswer: trimmed,
                    correctedAnswer: exercise.expectedAnswer,
                    explanation: synonymHint.explanation,
                    scheduleNote: "Your answer is counted and the task is done. The studied word keeps its current review date.",
                    comparisonExpression: trimmed,
                    contrastScript: synonymHint.contrastPair,
                    countedAsAssessed: true,
                    countedAsCorrect: true,
                    gradedLocally: false
                )
                self.finalizeResult(result, in: live)
                return
            }

            // Check scripted typo or 1-character edit distance -> Almost correct (quality 3)
            if let typoHint = exercise.card.demoTypoHint,
               self.normalize(typoHint.triggerInput, language: exercise.answerLanguage) == normalizedInput ||
               (exercise.card.dictionaryForm.lowercased() == "grundsätzlich" && trimmed.lowercased() == "gründsätzlich") {
                Haptics.warning()
                self.applyScheduleOutcome(for: exercise.card.id, quality: 3, session: &live)
                let result = ExerciseResult(
                    clientEventId: "ios-\(UUID().uuidString)",
                    exercise: exercise,
                    status: .almostCorrect,
                    learnerAnswer: trimmed,
                    correctedAnswer: exercise.expectedAnswer,
                    explanation: typoHint.note,
                    scheduleNote: "Schedule updated (quality 3 · smaller interval boost)",
                    comparisonExpression: nil,
                    contrastScript: nil,
                    countedAsAssessed: true,
                    countedAsCorrect: true,
                    gradedLocally: false
                )
                self.finalizeResult(result, in: live)
                return
            }

            if !exercise.type.isChoice && self.levenshteinDistance(normalizedInput, self.normalize(exercise.expectedAnswer, language: exercise.answerLanguage)) == 1 && normalizedInput.count >= 5 {
                Haptics.warning()
                self.applyScheduleOutcome(for: exercise.card.id, quality: 3, session: &live)
                let result = ExerciseResult(
                    clientEventId: "ios-\(UUID().uuidString)",
                    exercise: exercise,
                    status: .almostCorrect,
                    learnerAnswer: trimmed,
                    correctedAnswer: exercise.expectedAnswer,
                    explanation: "Minor one-letter spelling slip in «\(trimmed)» — accepted as almost correct.",
                    scheduleNote: "Schedule updated (quality 3)",
                    comparisonExpression: nil,
                    contrastScript: nil,
                    countedAsAssessed: true,
                    countedAsCorrect: true,
                    gradedLocally: false
                )
                self.finalizeResult(result, in: live)
                return
            }

            // Otherwise -> Rejected (quality 1)
            Haptics.error()
            self.applyScheduleOutcome(for: exercise.card.id, quality: 1, session: &live)
            let result = ExerciseResult(
                clientEventId: "ios-\(UUID().uuidString)",
                exercise: exercise,
                status: .notQuite,
                learnerAnswer: trimmed,
                correctedAnswer: exercise.expectedAnswer,
                explanation: self.rejectionFeedback(for: exercise, learnerAnswer: trimmed),
                scheduleNote: "Reset to Relearning · returns in 10 minutes as multiple choice",
                comparisonExpression: nil,
                contrastScript: nil,
                countedAsAssessed: true,
                countedAsCorrect: false,
                gradedLocally: false
            )
            self.finalizeResult(result, in: live)
        }
    }

    func retryFailedGrading() {
        guard let session = activeSession, session.gradingFailedAwaitingRetry else { return }
        submitAnswer(session.pendingFailedAnswer)
    }

    func continueWithoutGradeAfterFailure() {
        guard var session = activeSession, let exercise = session.currentExercise else { return }
        session.gradingFailedAwaitingRetry = false
        session.excludedCardIdsThisSession.insert(exercise.card.id)
        let result = ExerciseResult(
            clientEventId: "ios-\(UUID().uuidString)",
            exercise: exercise,
            status: .ungraded,
            learnerAnswer: session.pendingFailedAnswer,
            correctedAnswer: exercise.expectedAnswer,
            explanation: "Continued without a grade while AI grading was unavailable. Progress unchanged.",
            scheduleNote: "No penalty · schedule unchanged",
            comparisonExpression: nil,
            contrastScript: nil,
            countedAsAssessed: false,
            countedAsCorrect: false,
            gradedLocally: false
        )
        enqueueReviewSyncIfNeeded(result: result, quality: 0, affectsSchedule: false, gradingSource: "deterministic")
        finalizeResult(result, in: session)
    }

    func skipCurrentExercise() {
        guard var session = activeSession,
              let exercise = session.currentExercise,
              session.currentResult == nil else { return }
        Haptics.light()
        session.gradingFailedAwaitingRetry = false
        session.excludedCardIdsThisSession.insert(exercise.card.id)
        let result = ExerciseResult(
            clientEventId: "ios-\(UUID().uuidString)",
            exercise: exercise,
            status: .skipped,
            learnerAnswer: "",
            correctedAnswer: exercise.expectedAnswer,
            explanation: "Skipped without penalty. Your progress and review date are unchanged.",
            scheduleNote: nil,
            comparisonExpression: nil,
            contrastScript: nil,
            countedAsAssessed: false,
            countedAsCorrect: false,
            gradedLocally: true
        )
        enqueueReviewSyncIfNeeded(result: result, quality: 0, affectsSchedule: false, gradingSource: "deterministic")
        finalizeResult(result, in: session)
    }

    func advanceToNextExercise() {
        guard var session = activeSession else { return }
        session.currentResult = nil
        session.gradingFailedAwaitingRetry = false
        session.duplicateSubmitNotice = nil

        if session.mode == .reminder && session.exercisesIssuedCount >= 5 {
            stopCurrentSession(closingMessage: "5-word reminder review complete.")
            return
        }

        if session.mode == .quick && session.quickTimeExpired {
            stopCurrentSession(closingMessage: "Five minutes are up.")
            return
        }

        if let next = pickNextExercise(for: &session) {
            session.currentExercise = next
            activeSession = session
        } else {
            stopCurrentSession(closingMessage: "Nothing more to review right now.")
        }
    }

    private func finalizeResult(_ result: ExerciseResult, in session: ActiveSessionState) {
        var updated = session
        updated.completedCount += 1
        if result.countedAsAssessed {
            updated.assessedCount += 1
            if result.countedAsCorrect {
                updated.correctCount += 1
            }
        }
        updated.currentResult = result
        activeSession = updated
    }

    private func applyScheduleOutcome(for cardId: UUID, quality: Int, session: inout ActiveSessionState) {
        guard let idx = cards.firstIndex(where: { $0.id == cardId }) else { return }
        let card = cards[idx]

        // Quick session only updates schedule for new or due cards
        if session.mode == .quick && !(card.isDue || card.stage == .new) {
            return
        }
        guard session.mode.affectsSchedule else { return }

        if quality < 3 {
            cards[idx].streak = 0
            cards[idx].lapses += 1
            cards[idx].ease = max(1.3, cards[idx].ease - 0.2)
            cards[idx].intervalDays = 0
            cards[idx].stage = .relearning
            cards[idx].isDue = true
        } else {
            if quality == 5 { cards[idx].ease += 0.10 }
            else if quality == 3 { cards[idx].ease = max(1.3, cards[idx].ease - 0.14) }

            cards[idx].streak += 1
            if cards[idx].streak == 1 {
                cards[idx].intervalDays = 1
            } else if cards[idx].streak == 2 {
                cards[idx].intervalDays = 3
            } else {
                cards[idx].intervalDays = (cards[idx].intervalDays * cards[idx].ease * 10).rounded() / 10
            }

            if cards[idx].streak >= 5 || cards[idx].intervalDays >= 21 {
                cards[idx].stage = .mastered
            } else if cards[idx].streak >= 3 {
                cards[idx].stage = .consolidation
            } else {
                cards[idx].stage = .familiarisation
            }
            cards[idx].isDue = false
        }

        // Update today's activity counter
        todayReviewsDeltaByLanguage[card.language, default: 0] += 1
        todayDistinctByLanguage[card.language, default: 0] += 1
        if var points = weeklyActivityByLanguage[card.language], !points.isEmpty {
            let last = points.removeLast()
            points.append(DailyActivityPoint(dayLabel: last.dayLabel, reviews: last.reviews + 1, distinctCards: last.distinctCards + 1))
            weeklyActivityByLanguage[card.language] = points
        }
    }

    private func scheduleBadgeNote(for cardId: UUID, mode: SessionMode, cardWasEligible: Bool) -> String {
        if mode == .quick && !cardWasEligible {
            return "Early review · counted in session, schedule unchanged"
        }
        guard let card = cards.first(where: { $0.id == cardId }) else { return "" }
        let days = card.intervalDays == floor(card.intervalDays) ? "\(Int(card.intervalDays))" : String(format: "%.1f", card.intervalDays)
        return "Stage: \(card.stage.rawValue) · next review in \(days)d"
    }

    private func rejectionFeedback(for exercise: Exercise, learnerAnswer: String) -> String {
        if exercise.card.kind == .noun, let article = exercise.card.article,
           !learnerAnswer.lowercased().hasPrefix(article.lowercased() + " ") {
            return "Remember to include the article (\(article)) with the noun."
        }
        if exercise.card.kind == .verbWithGovernment, let gov = exercise.card.government {
            return "Check the verb and required government (\(gov))."
        }
        return "Doesn't match the visible prompt. Review the form and example below."
    }

    // MARK: - Normalization & Local Match (Section 5.3)

    private func isLocalExactMatch(input: String, exercise: Exercise) -> Bool {
        let normInput = normalize(input, language: exercise.answerLanguage)
        for candidate in exercise.acceptedExactForms {
            if normalize(candidate, language: exercise.answerLanguage) == normInput {
                return true
            }
        }
        return false
    }

    private func normalize(_ raw: String, language: LanguageCode) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trailingPunct = CharacterSet(charactersIn: ".!?,;:")
        while let last = text.unicodeScalars.last, trailingPunct.contains(last) {
            text.removeLast()
        }
        text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")

        if language == .de {
            // Note: keep "gründsätzlich" distinct so our demo typo triggers Almost correct
            if text != "gründsätzlich" {
                text = text
                    .replacingOccurrences(of: "ä", with: "ae")
                    .replacingOccurrences(of: "ö", with: "oe")
                    .replacingOccurrences(of: "ü", with: "ue")
                    .replacingOccurrences(of: "ß", with: "ss")
            }
            text = text
                .replacingOccurrences(of: "akkusativ", with: "akk")
                .replacingOccurrences(of: "akk.", with: "akk")
                .replacingOccurrences(of: "dativ", with: "dat")
                .replacingOccurrences(of: "dat.", with: "dat")
                .replacingOccurrences(of: " + ", with: " ")
        }
        return text
    }

    private func levenshteinDistance(_ a: String, _ b: String) -> Int {
        let s = Array(a)
        let t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var prev = Array(0...t.count)
        var curr = Array(repeating: 0, count: t.count + 1)
        for i in 1...s.count {
            curr[0] = i
            for j in 1...t.count {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            prev = curr
        }
        return prev[t.count]
    }

    // MARK: - Contrast & Context Engines

    func beginContrastQuestions() {
        guard var session = activeSession else { return }
        session.contrastShowingLesson = false
        activeSession = session
    }

    func selectContrastChoice(_ choice: ContrastChoice) {
        guard var session = activeSession,
              let script = session.contrastScript,
              session.contrastIndex < script.questions.count,
              session.contrastSelectedChoice == nil else { return }

        let q = script.questions[session.contrastIndex]
        session.contrastSelectedChoice = choice
        session.completedCount += 1
        session.assessedCount += 1
        if choice == q.correctChoice {
            session.correctCount += 1
            Haptics.success()
        } else {
            Haptics.error()
        }
        activeSession = session
    }

    func nextContrastQuestion() {
        guard var session = activeSession, let script = session.contrastScript else { return }
        if session.contrastIndex + 1 < script.questions.count {
            session.contrastIndex += 1
            session.contrastSelectedChoice = nil
            activeSession = session
        } else {
            stopCurrentSession(closingMessage: "Contrast practice finished. Schedules unchanged.")
        }
    }

    private func generateNextContextExercise(sessionId: UUID) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(750))
            guard var session = self.activeSession, session.id == sessionId else { return }
            let bank = self.contextBank[session.language] ?? []
            guard !bank.isEmpty else {
                session.isGeneratingContext = false
                session.contextUnavailableMessage = "No context prompts available for this language."
                self.activeSession = session
                return
            }
            let item = bank[session.contextIndex % bank.count]
            session.contextIndex += 1
            session.isGeneratingContext = false
            session.currentContextExercise = item
            session.currentContextResult = nil
            self.activeSession = session
        }
    }

    func submitContextAnswer(_ answer: String) {
        guard var session = activeSession,
              let exercise = session.currentContextExercise else { return }
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if simConfig.aiUnavailable {
            session.contextUnavailableMessage = "AI became unavailable. Context practice ended without affecting progress."
            activeSession = session
            return
        }

        session.isCheckingAnswer = true
        let sessionId = session.id
        activeSession = session

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard var live = self.activeSession, live.id == sessionId else { return }
            live.isCheckingAnswer = false
            let accepted = trimmed.count >= 6
            live.completedCount += 1
            live.assessedCount += 1
            if accepted {
                live.correctCount += 1
                Haptics.success()
            } else {
                Haptics.warning()
            }
            live.currentContextResult = ContextResult(
                exercise: exercise,
                learnerAnswer: trimmed,
                isAccepted: accepted,
                feedback: accepted
                    ? "Natural phrasing for this situation! Free production does not require any hidden word."
                    : "A bit too short to fulfill the situation clearly. Compare with the reference phrasing below."
            )
            self.activeSession = live
        }
    }

    func requestNextContextExercise() {
        guard var session = activeSession else { return }
        if simConfig.aiUnavailable {
            session.contextUnavailableMessage = "AI is unavailable. Core Practice still works."
            activeSession = session
            return
        }
        session.currentContextResult = nil
        session.currentContextExercise = nil
        session.isGeneratingContext = true
        activeSession = session
        generateNextContextExercise(sessionId: session.id)
    }

    // MARK: - Quick Timer

    private func startQuickCountdown(sessionId: UUID) {
        cancelQuickTimer()
        quickTimerTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard var session = self.activeSession, session.id == sessionId, session.mode == .quick else {
                    break
                }
                if session.quickRemainingSeconds > 1 {
                    session.quickRemainingSeconds -= 1
                    self.activeSession = session
                } else {
                    session.quickRemainingSeconds = 0
                    session.quickTimeExpired = true
                    self.activeSession = session
                    Haptics.warning()
                    self.stopCurrentSession(closingMessage: "Five minutes are up.")
                    break
                }
            }
        }
    }

    private func cancelQuickTimer() {
        quickTimerTask?.cancel()
        quickTimerTask = nil
    }

    // MARK: - Tutor & Card Proposals

    var isTutorUnavailable: Bool {
        simConfig.aiUnavailable || (connectionConfig.useServerBackend && !serverTutorAvailable)
    }

    func openExplainSheet(for result: ExerciseResult) {
        let lang = result.exercise.card.language
        if connectionConfig.useServerBackend {
            explainSheetResult = result
            guard !explainedEventIds.contains(result.clientEventId),
                  !tutorReplyingLanguages.contains(lang) else { return }
            requestTutorReply(
                TutorMessageRequestDTO(explainTaskId: result.clientEventId, language: lang.rawValue),
                in: lang,
                contextTag: "Explaining: \(result.exercise.card.visibleForm)"
            )
            return
        }
        if !simConfig.aiUnavailable {
            let reply = TutorMessage(
                id: UUID(),
                language: lang,
                isLearner: false,
                text: buildTutorExplanation(for: result),
                timestamp: Date(),
                contextTag: "Explaining: \(result.exercise.card.visibleForm)",
                proposal: nil
            )
            tutorThreads[lang, default: []].append(reply)
        }
        explainSheetResult = result
    }

    private func buildTutorExplanation(for result: ExerciseResult) -> String {
        let card = result.exercise.card
        switch result.status {
        case .fits:
            return "Your answer **\(result.learnerAnswer)** genuinely fits the prompt, so it counted in the session. We kept **\(card.visibleForm)** on its existing schedule so you'll still recall it in context next time (preferring a cloze)."
        case .almostCorrect:
            return "You recalled **\(card.visibleForm)** on your own—only a minor spelling slip (\(result.explanation ?? "letter detail")). That's why it earned a smaller interval step instead of resetting your streak."
        case .notQuite:
            return "For «\(card.sense)», **\(card.visibleForm)** is the target form. Notice the usage: _\(card.example)_. Because it was missed, it returns in 10 minutes as an easier multiple-choice check."
        default:
            return "**\(card.visibleForm)** (\(card.translation)) is typically used when: \(card.usageContext). Example: _\(card.example)_."
        }
    }

    func sendTutorMessage(_ text: String, in language: LanguageCode) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !tutorReplyingLanguages.contains(language) else { return }

        tutorThreads[language, default: []].append(
            TutorMessage(
                id: UUID(),
                language: language,
                isLearner: true,
                text: trimmed,
                timestamp: Date(),
                contextTag: nil,
                proposal: nil
            )
        )

        if connectionConfig.useServerBackend {
            requestTutorReply(
                TutorMessageRequestDTO(text: trimmed, language: language.rawValue),
                in: language,
                contextTag: nil
            )
            return
        }

        if simConfig.aiUnavailable {
            tutorThreads[language, default: []].append(
                TutorMessage(
                    id: UUID(),
                    language: language,
                    isLearner: false,
                    text: "Tutor is unavailable right now (AI offline or over monthly budget). Core Practice and Quick training still work normally.",
                    timestamp: Date(),
                    contextTag: "AI unavailable",
                    proposal: nil
                )
            )
            return
        }

        let lower = trimmed.lowercased()
        if lower.contains("propos") || lower.contains("add") || lower.contains("card") || lower.contains("word") {
            let deckName = activeDecks(for: language).first?.name ?? "Core"
            let sampleItem = makeSampleProposalItem(for: language)
            let proposal = CardProposal(
                id: UUID(),
                language: language,
                targetDeckName: deckName,
                items: [sampleItem],
                resolution: .pending,
                outcomeSummary: nil
            )
            tutorThreads[language, default: []].append(
                TutorMessage(
                    id: UUID(),
                    language: language,
                    isLearner: false,
                    text: "Here is a validated card proposal for **\(deckName)**. Review the sense, context, and example, then tap Add to save it.",
                    timestamp: Date(),
                    contextTag: "Card proposal",
                    proposal: proposal
                )
            )
        } else {
            let due = dueCount(for: language)
            let level = language.cefrLevel.rawValue
            tutorThreads[language, default: []].append(
                TutorMessage(
                    id: UUID(),
                    language: language,
                    isLearner: false,
                    text: "Good question for your **\(language.displayName) (\(level))** track! You currently have \(due) due cards. Keep answers concise and in context — ask me to **propose a card** if you want to save a new phrase to a deck.",
                    timestamp: Date(),
                    contextTag: nil,
                    proposal: nil
                )
            )
        }
    }

    // MARK: Server tutor

    private func requestTutorReply(
        _ payload: TutorMessageRequestDTO,
        in language: LanguageCode,
        contextTag: String?
    ) {
        let config = connectionConfig
        tutorReplyingLanguages.insert(language)
        Task { @MainActor in
            var failure: String?
            var reply: TutorReplyDTO?
            do {
                if simConfig.aiUnavailable {
                    throw APIClientError.aiUnavailable("")
                }
                if payload.explainTaskId != nil {
                    // The tutor reads the exercise on the server, so the result has to be there first.
                    await flushOutboxOnly()
                }
                reply = try await apiClient.sendTutorMessage(payload, config: config)
            } catch {
                failure = tutorFailureText(for: error)
            }

            // A reply for a previous server or learner must not land in the current thread.
            guard config == connectionConfig else { return }
            tutorReplyingLanguages.remove(language)

            if let failure {
                appendTutorMessage(failure, in: language, contextTag: "Tutor unavailable")
                return
            }
            guard let reply else { return }
            if let taskId = payload.explainTaskId {
                explainedEventIds.insert(taskId)
            }
            appendTutorMessage(reply.text, in: language, contextTag: contextTag)
            for proposal in reply.proposals {
                appendTutorMessage(
                    "Nothing is saved until you tap Add.",
                    in: language,
                    contextTag: "Card proposal",
                    proposal: makeProposal(from: proposal, fallbackLanguage: language)
                )
            }
        }
    }

    private func appendTutorMessage(
        _ text: String,
        in language: LanguageCode,
        contextTag: String?,
        proposal: CardProposal? = nil
    ) {
        tutorThreads[language, default: []].append(
            TutorMessage(
                id: UUID(),
                language: language,
                isLearner: false,
                text: text,
                timestamp: Date(),
                contextTag: contextTag,
                proposal: proposal
            )
        )
    }

    private func tutorFailureText(for error: Error) -> String {
        let training = "Practice and Quick training still work normally."
        switch error {
        case APIClientError.aiUnavailable(let detail) where detail.contains("budget_exceeded"):
            return "Your monthly tutor budget is used up. \(training)"
        case APIClientError.httpError(404, let detail) where detail.contains("task_not_found"):
            return "This result hasn't reached the server yet. Close this sheet and tap Explain again in a moment."
        case APIClientError.networkUnavailable:
            return "Couldn't reach your server. Check the connection and try again. \(training)"
        case APIClientError.notConfigured, APIClientError.invalidURL, APIClientError.unauthorized:
            return "The server connection isn't set up correctly. Check it under server settings."
        default:
            return "The tutor is temporarily unavailable. \(training)"
        }
    }

    private func makeProposal(from dto: TutorProposalDTO, fallbackLanguage: LanguageCode) -> CardProposal {
        CardProposal(
            id: UUID(),
            language: LanguageCode(rawValue: dto.language) ?? fallbackLanguage,
            targetDeckName: dto.deckName,
            items: dto.cards.map { card in
                ProposedCardItem(
                    id: UUID(),
                    dictionaryForm: card.dictionaryForm,
                    kind: CardKind(serverValue: card.kind),
                    translation: card.translation,
                    sense: card.sense,
                    usageContext: card.usageContext,
                    government: card.government,
                    example: card.example,
                    pronunciation: card.pronunciation,
                    warning: card.warnings.isEmpty ? nil : card.warnings.joined(separator: "\n"),
                    alreadyExists: false
                )
            },
            resolution: .pending,
            outcomeSummary: nil,
            serverId: dto.id
        )
    }

    private func resolveServerProposal(
        serverId: String,
        messageId: UUID,
        threadLanguage: LanguageCode,
        approve: Bool
    ) {
        let config = connectionConfig
        updateProposal(messageId, in: threadLanguage) { $0.isResolving = true }
        Task { @MainActor in
            do {
                let result = try await apiClient.resolveProposal(id: serverId, accept: approve, config: config)
                guard config == connectionConfig else { return }
                updateProposal(messageId, in: threadLanguage) { proposal in
                    proposal.isResolving = false
                    proposal.resolution = approve ? .added : .rejected
                    if !approve {
                        proposal.outcomeSummary = "Proposal dismissed — nothing saved."
                    } else if result.alreadyExisted > 0 {
                        proposal.outcomeSummary = "Added \(result.added), already existed \(result.alreadyExisted)."
                    } else {
                        proposal.outcomeSummary = "Added \(result.added) card\(result.added == 1 ? "" : "s") to \(proposal.targetDeckName)."
                    }
                }
                if approve {
                    Haptics.success()
                    await syncWithServer()
                } else {
                    Haptics.light()
                }
            } catch APIClientError.httpError(404, _) {
                // Already resolved elsewhere, or a retry after a lost response: show the server's decks.
                guard config == connectionConfig else { return }
                updateProposal(messageId, in: threadLanguage) { proposal in
                    proposal.isResolving = false
                    proposal.resolution = .rejected
                    proposal.outcomeSummary = "This proposal was already handled."
                }
                await syncWithServer()
            } catch {
                guard config == connectionConfig else { return }
                updateProposal(messageId, in: threadLanguage) { $0.isResolving = false }
                showToast("Couldn't update the proposal. Try again.")
            }
        }
    }

    private func updateProposal(_ messageId: UUID, in language: LanguageCode, _ change: (inout CardProposal) -> Void) {
        guard var thread = tutorThreads[language],
              let idx = thread.firstIndex(where: { $0.id == messageId }),
              var proposal = thread[idx].proposal else { return }
        change(&proposal)
        thread[idx].proposal = proposal
        tutorThreads[language] = thread
    }

    private func makeSampleProposalItem(for language: LanguageCode) -> ProposedCardItem {
        switch language {
        case .de:
            return ProposedCardItem(
                id: UUID(),
                dictionaryForm: "nachvollziehen",
                kind: .verb,
                translation: "понять ход мыслей, проследить логику",
                sense: "понять, как человек пришёл к такому выводу",
                usageContext: "На ревью вы говорите, что хорошо понимаете аргументацию коллеги",
                government: "Akk (no preposition)",
                example: "Ich kann deine Entscheidung gut nachvollziehen.",
                pronunciation: "[ˈnaːxfɔlˌtsiːən]",
                warning: nil,
                alreadyExists: false
            )
        case .en:
            return ProposedCardItem(
                id: UUID(),
                dictionaryForm: "cut corners",
                kind: .phrase,
                translation: "срезать углы, сэкономить на качестве",
                sense: "сделать задачу быстрее в ущерб качеству или правилам",
                usageContext: "Предупреждаете команду не пропускать тесты перед релизом",
                government: nil,
                example: "We shouldn't cut corners on data validation just to hit Friday.",
                pronunciation: "/kʌt ˈkɔː.nərz/",
                warning: nil,
                alreadyExists: false
            )
        case .es:
            return ProposedCardItem(
                id: UUID(),
                dictionaryForm: "aprovechar",
                kind: .verb,
                translation: "воспользоваться (моментом / шансом)",
                sense: "извлечь пользу из хорошей возможности или погоды",
                usageContext: "Говорите, что хотите использовать солнечное утро для прогулки",
                government: nil,
                example: "Quiero aprovechar el buen tiempo hoy.",
                pronunciation: "[a.pɾo.βeˈtʃaɾ]",
                warning: nil,
                alreadyExists: false
            )
        }
    }

    func resolveProposal(messageId: UUID, language: LanguageCode, approve: Bool) {
        guard var thread = tutorThreads[language],
              let idx = thread.firstIndex(where: { $0.id == messageId }),
              var proposal = thread[idx].proposal,
              proposal.resolution == .pending, !proposal.isResolving else { return }

        if let serverId = proposal.serverId {
            resolveServerProposal(serverId: serverId, messageId: messageId, threadLanguage: language, approve: approve)
            return
        }

        if approve {
            var addedCount = 0
            var existedCount = 0
            let targetDeck = decks.first { $0.language == language && $0.name == proposal.targetDeckName }
                ?? activeDecks(for: language).first

            for item in proposal.items {
                let exists = item.alreadyExists || cards.contains {
                    $0.language == language && $0.dictionaryForm.lowercased() == item.dictionaryForm.lowercased()
                }
                if exists {
                    existedCount += 1
                } else if let deck = targetDeck {
                    let newCard = Card(
                        id: UUID(),
                        language: language,
                        deckId: deck.id,
                        dictionaryForm: item.dictionaryForm,
                        recallForm: nil,
                        kind: item.kind,
                        translation: item.translation,
                        sense: item.sense,
                        usageContext: item.usageContext,
                        example: item.example,
                        pronunciation: item.pronunciation,
                        government: item.government,
                        article: nil,
                        singularBare: nil,
                        pluralFull: nil,
                        isPluralRecall: false,
                        verbStrip: nil,
                        verbForms: [],
                        cloze: nil,
                        phraseType: item.kind == .phrase ? .fixed : nil,
                        acceptedAliases: [],
                        demoSynonyms: [:],
                        demoTypoHint: nil,
                        status: .active,
                        stage: .new,
                        streak: 0,
                        lapses: 0,
                        ease: 2.5,
                        intervalDays: 0,
                        isDue: false
                    )
                    cards.append(newCard)
                    addedCount += 1
                }
            }

            proposal.resolution = .added
            if existedCount > 0 {
                proposal.outcomeSummary = "Added \(addedCount), already existed \(existedCount)."
            } else {
                proposal.outcomeSummary = "Added \(addedCount) card\(addedCount == 1 ? "" : "s") to \(proposal.targetDeckName)."
            }
            Haptics.success()
        } else {
            proposal.resolution = .rejected
            proposal.outcomeSummary = "Proposal dismissed — nothing saved."
            Haptics.light()
        }

        thread[idx].proposal = proposal
        tutorThreads[language] = thread
    }

    // MARK: - Archive & Reports

    func archiveCard(_ cardId: UUID) {
        guard let idx = cards.firstIndex(where: { $0.id == cardId }) else { return }
        let lang = cards[idx].language
        let serverWordId = cards[idx].serverId
        cards[idx].status = .archived
        cards[idx].isDue = false
        if let archive = archiveDeck(for: lang) {
            cards[idx].deckId = archive.id
        }
        Haptics.light()
        showToast("Moved «\(cards[idx].visibleForm)» to Archive. History preserved.")

        if var session = activeSession {
            session.excludedCardIdsThisSession.insert(cardId)
            activeSession = session
        }

        if connectionConfig.useServerBackend, let wordId = serverWordId {
            outbox.archives.append(
                OutboxArchiveEvent(clientEventId: "ios-arch-\(UUID().uuidString)", wordId: wordId)
            )
            cacheStore.saveOutbox(outbox)
            Task { @MainActor in
                await self.flushOutboxOnly()
            }
        }
    }

    func createReport(for result: ExerciseResult, category: ReportCategory) -> ProblemReport {
        let card = result.exercise.card
        let removed = category.removesCardFromTraining
        if removed, let idx = cards.firstIndex(where: { $0.id == card.id }) {
            cards[idx].status = .needsFix
            cards[idx].isDue = false
            if var session = activeSession {
                session.excludedCardIdsThisSession.insert(card.id)
                activeSession = session
            }
        }
        let report = ProblemReport(
            id: UUID(),
            language: card.language,
            cardForm: card.visibleForm,
            category: category,
            comment: nil,
            createdAt: Date(),
            removedFromTraining: removed
        )
        reports.insert(report, at: 0)
        Haptics.light()

        if connectionConfig.useServerBackend, let wordId = card.serverId {
            let apiCategory: String = {
                switch category {
                case .cardError: return "card"
                case .unclearQuestion: return "exercise"
                case .disagreeGrade, .gradingAuto: return "grading"
                }
            }()
            let eventId = "ios-rep-\(UUID().uuidString)"
            reportOutboxIdByLocalId[report.id] = eventId
            outbox.reports.append(
                OutboxReportEvent(
                    clientEventId: eventId,
                    taskId: result.clientEventId,
                    wordId: wordId,
                    category: apiCategory,
                    comment: nil
                )
            )
            cacheStore.saveOutbox(outbox)
            Task { @MainActor in
                await self.flushOutboxOnly()
            }
        }
        return report
    }

    func attachComment(_ comment: String, to reportId: UUID) {
        guard let idx = reports.firstIndex(where: { $0.id == reportId }) else { return }
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return }
        let clamped = String(trimmed.prefix(2000))
        reports[idx].comment = clamped

        if let outboxEventId = reportOutboxIdByLocalId[reportId],
           let rIdx = outbox.reports.firstIndex(where: { $0.clientEventId == outboxEventId }) {
            outbox.reports[rIdx].comment = clamped
            cacheStore.saveOutbox(outbox)
            Task { @MainActor in
                await self.flushOutboxOnly()
            }
        }
    }

    // MARK: - Reset & Helpers

    func resetPrototypeData() {
        cancelQuickTimer()
        activeSession = nil
        latestSummary = nil
        preferClozeCardIds = []
        simConfig = PrototypeSimulatorConfig()
        decks = MockData.makeDecks()
        cards = MockData.makeCards()
        contextBank = MockData.makeContextExercises(for: cards)
        tutorThreads = MockData.makeTutorMessages()
        reports = MockData.makeInitialReports()
        showToast("Prototype data reset.")
    }

    /// Prototype helper: opens a Practice session starting directly on a requested exercise type.
    func startPracticePreviewing(exerciseType: ExerciseType) {
        let lang = activeLanguage
        cancelQuickTimer()
        latestSummary = nil

        var session = ActiveSessionState(mode: .practice, language: lang, deckId: nil)
        let langCards = cards(for: lang, activeOnly: true)
        let fallbackCards = cards.filter { $0.status == .active }

        let matchingCard: Card? = {
            switch exerciseType {
            case .cloze:
                return langCards.first { $0.cloze != nil && $0.kind != .noun && $0.kind != .phrase }
                    ?? fallbackCards.first { $0.cloze != nil && $0.kind != .noun && $0.kind != .phrase }
            case .phraseCloze:
                return langCards.first { $0.kind == .phrase && $0.cloze != nil }
                    ?? fallbackCards.first { $0.kind == .phrase && $0.cloze != nil }
            case .nounArticle:
                return fallbackCards.first { $0.language.isReferenceGrammarPack && $0.kind == .noun && !$0.isPluralRecall && $0.article != nil }
            case .nounPlural:
                return fallbackCards.first { $0.language.isReferenceGrammarPack && $0.kind == .noun && !$0.isPluralRecall && $0.pluralFull != nil }
            case .verbForm:
                return fallbackCards.first { $0.language.isReferenceGrammarPack && !$0.verbForms.isEmpty }
            case .government:
                return fallbackCards.first { $0.language.isReferenceGrammarPack && $0.kind == .verbWithGovernment && $0.government != nil }
            case .recognitionTargetToNative, .recognitionNativeToTarget:
                return langCards.first { $0.stage == .new } ?? langCards.first
            case .recall:
                return langCards.first { $0.stage == .familiarisation } ?? langCards.first
            }
        }()

        guard let card = matchingCard else { return }
        session = ActiveSessionState(mode: .practice, language: card.language, deckId: nil)
        session.exercisesIssuedCount = 1
        session.seenCountsThisSession[card.id] = 1
        session.lastExerciseType = exerciseType
        session.exerciseTypeCountsThisSession[exerciseType] = 1
        session.currentExercise = buildExerciseOfSpecificType(exerciseType, for: card, session: session)
        activeSession = session
    }

    private func buildExerciseOfSpecificType(_ chosenType: ExerciseType, for card: Card, session: ActiveSessionState) -> Exercise {
        let sameLanguageCards = cards(for: card.language, activeOnly: false).filter { $0.id != card.id }
        switch chosenType {
        case .cloze:
            if let cloze = card.cloze {
                return Exercise(
                    id: UUID(), card: card, type: .cloze,
                    promptTitle: "Fill the gap in \(card.language.displayName)",
                    promptMain: cloze.sentenceWithBlank,
                    situationHint: card.usageContext.isEmpty ? card.sense : "\(card.sense) · \(card.usageContext)",
                    shapeHint: "Missing word in context",
                    grammarMetaPrimary: card.sense, grammarMetaSecondary: nil,
                    answerLanguage: card.language, options: [],
                    expectedAnswer: cloze.blankAnswer, acceptedExactForms: [cloze.blankAnswer]
                )
            }
        case .phraseCloze:
            if let cloze = card.cloze {
                return Exercise(
                    id: UUID(), card: card, type: .phraseCloze,
                    promptTitle: "Complete the phrase in \(card.language.displayName)",
                    promptMain: cloze.sentenceWithBlank,
                    situationHint: card.usageContext.isEmpty ? card.sense : "\(card.sense) · \(card.usageContext)",
                    shapeHint: "As a whole phrase",
                    grammarMetaPrimary: card.sense, grammarMetaSecondary: nil,
                    answerLanguage: card.language, options: [],
                    expectedAnswer: cloze.blankAnswer, acceptedExactForms: [cloze.blankAnswer, card.visibleForm] + card.acceptedAliases
                )
            }
        case .nounArticle:
            let bare = card.singularBare ?? card.visibleForm
            let expected = "\(card.article ?? "der") \(bare)"
            return Exercise(
                id: UUID(), card: card, type: .nounArticle,
                promptTitle: "Choose the correct full form", promptMain: bare,
                situationHint: card.translation, shapeHint: "der / die / das + noun",
                grammarMetaPrimary: "Article", grammarMetaSecondary: card.translation,
                answerLanguage: card.language, options: ["der \(bare)", "die \(bare)", "das \(bare)"],
                expectedAnswer: expected, acceptedExactForms: [expected]
            )
        case .nounPlural:
            let plural = card.pluralFull ?? card.visibleForm
            return Exercise(
                id: UUID(), card: card, type: .nounPlural,
                promptTitle: "What is the plural form?", promptMain: card.visibleForm,
                situationHint: card.translation, shapeHint: "Plural · «die» is added for you",
                grammarMetaPrimary: "Singular → Plural", grammarMetaSecondary: card.translation,
                answerLanguage: card.language, options: [],
                expectedAnswer: plural, acceptedExactForms: [plural]
            )
        case .verbForm:
            if let formPrompt = card.verbForms.first {
                return Exercise(
                    id: UUID(), card: card, type: .verbForm,
                    promptTitle: "Conjugate in \(card.language.displayName)", promptMain: card.visibleForm,
                    situationHint: card.sense, shapeHint: "Verb form (with or without subject)",
                    grammarMetaPrimary: formPrompt.tense, grammarMetaSecondary: formPrompt.person,
                    answerLanguage: card.language, options: [],
                    expectedAnswer: formPrompt.expectedForm,
                    acceptedExactForms: [formPrompt.expectedForm] + formPrompt.acceptedWithSubject
                )
            }
        case .government:
            let gov = card.government ?? "an + Akk"
            let verbHead = card.visibleForm.components(separatedBy: " ").first ?? card.visibleForm
            let isDirect = gov.lowercased().contains("no preposition")
            let options = isDirect ? ["Akk", "Dat", "Gen", "Nom"] : [gov, "über + Akk", "mit + Dat", "für + Akk"].uniqued().shuffled()
            let expected = isDirect ? (gov.components(separatedBy: " ").first ?? "Akk") : gov
            return Exercise(
                id: UUID(), card: card, type: .government,
                promptTitle: isDirect ? "Which case? (No preposition needed)" : "Which preposition and case?",
                promptMain: verbHead, situationHint: card.sense,
                shapeHint: isDirect ? "Direct object case" : "Preposition + case",
                grammarMetaPrimary: isDirect ? "Direct government" : "Government",
                grammarMetaSecondary: isDirect ? "No preposition" : "Preposition + case",
                answerLanguage: card.language, options: options,
                expectedAnswer: expected, acceptedExactForms: [expected]
            )
        case .recognitionTargetToNative:
            let distractors = sameLanguageCards.prefix(3).map { $0.translation }
            return Exercise(
                id: UUID(), card: card, type: .recognitionTargetToNative,
                promptTitle: "What does this mean?", promptMain: card.visibleForm,
                situationHint: nil, shapeHint: nil,
                grammarMetaPrimary: "\(card.language.shortCode) → RU", grammarMetaSecondary: nil,
                answerLanguage: card.language, options: ([card.translation] + distractors).shuffled(),
                expectedAnswer: card.translation, acceptedExactForms: [card.translation]
            )
        case .recognitionNativeToTarget:
            let distractors = sameLanguageCards.prefix(3).map { $0.visibleForm }
            return Exercise(
                id: UUID(), card: card, type: .recognitionNativeToTarget,
                promptTitle: "How do you say in \(card.language.displayName)?", promptMain: card.translation,
                situationHint: nil, shapeHint: nil,
                grammarMetaPrimary: "RU → \(card.language.shortCode)", grammarMetaSecondary: nil,
                answerLanguage: card.language, options: ([card.visibleForm] + distractors).shuffled(),
                expectedAnswer: card.visibleForm, acceptedExactForms: [card.visibleForm]
            )
        case .recall:
            break
        }
        return buildExercise(for: card, mode: .practice, session: session)
    }

    // MARK: - Server Connection & Offline Sync

    func testServerConnection(_ config: ServerConnectionConfig) async -> Result<String, Error> {
        do {
            let health = try await apiClient.checkHealth(config: config)
            let aiText = health.aiGradingAvailable ? "AI grader ready" : "AI grader offline"
            return .success("Server reachable (\(health.status)) · \(aiText)")
        } catch {
            return .failure(error)
        }
    }

    /// Connects this device with a one-time code from the Telegram bot.
    @MainActor
    func connect(code: String, deviceName: String, config: ServerConnectionConfig) async throws {
        let paired = try await apiClient.pair(code: code, deviceName: deviceName, config: config)
        if cacheStore.loadBootstrapCache()?.payload.learner.id != paired.learnerId {
            // Another learner's words and unsent answers must not mix with this account.
            cacheStore.clearBootstrapCache()
            outbox = OfflineOutbox()
            cacheStore.saveOutbox(outbox)
            decks = []
            cards = []
            reports = []
            serverStatsOverall = nil
            serverStatsByDeck = [:]
            weeklyActivityByLanguage = [:]
            selectedDeckIdByLanguage = [.de: nil, .en: nil, .es: nil]
        }
        var connected = config
        connected.useServerBackend = true
        connected.bearerToken = paired.token
        saveServerConfig(connected, autoSync: false)
        learnerName = paired.learnerName
        await syncWithServer()
    }

    func saveServerConfig(_ newConfig: ServerConnectionConfig, autoSync: Bool = true) {
        var cleaned = newConfig
        if let normalized = newConfig.normalizedBaseURL {
            cleaned.baseURL = normalized.absoluteString
        }
        cleaned.bearerToken = newConfig.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned != connectionConfig {
            // Threads belong to one learner on one server (or to the demo).
            tutorThreads = cleaned.useServerBackend ? [:] : MockData.makeTutorMessages()
            tutorReplyingLanguages = []
            explainedEventIds = []
        }
        connectionConfig = cleaned
        cacheStore.saveConfig(cleaned)
        lastSyncError = nil

        if cleaned.useServerBackend {
            if let cached = cacheStore.loadBootstrapCache() {
                lastSyncedAt = cached.cachedAt
                applyBootstrap(cached.payload, autoSelectPreferredDeck: true)
            }
            if autoSync && cleaned.isConfigured {
                Task { @MainActor in
                    await self.syncWithServer()
                }
            }
        } else {
            // Return cleanly to demo mock dataset
            learnerName = nil
            serverStatsOverall = nil
            serverStatsByDeck = [:]
            decks = MockData.makeDecks()
            cards = MockData.makeCards()
            reports = MockData.makeInitialReports()
            weeklyActivityByLanguage = [
                .de: MockData.makeWeeklyActivity(for: .de),
                .en: MockData.makeWeeklyActivity(for: .en),
                .es: MockData.makeWeeklyActivity(for: .es)
            ]
            selectedDeckIdByLanguage = [.de: nil, .en: nil, .es: nil]
            showToast("Switched back to Demo mode.")
        }
    }

    @MainActor
    func syncWithServer() async {
        guard connectionConfig.isConfigured else { return }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            // 1. Flush any queued offline reviews, archives, and reports first (idempotent!)
            if !outbox.isEmpty {
                let response = try await apiClient.syncOutbox(outbox, config: connectionConfig)
                pruneOutbox(handledIds: Set(response.syncedEventIds + response.skippedEventIds))
            }

            // 2. Pull fresh canonical decks, cards, SRS progress, stats, and reports
            let bootstrap = try await apiClient.fetchBootstrap(
                config: connectionConfig, quizIsOn: quizSettings.isOn && quizNotificationsAllowed
            )
            cacheStore.saveBootstrapCache(bootstrap)
            lastSyncedAt = Date()
            lastSyncError = nil
            applyBootstrap(bootstrap, autoSelectPreferredDeck: selectedDeckId == nil)
            accessRevoked = false
            refreshQuiz()
        } catch {
            lastSyncError = error.localizedDescription
            if case APIClientError.unauthorized = error, !accessRevoked {
                accessRevoked = true
                refreshQuiz()
            }
        }
    }

    @MainActor
    func flushOutboxOnly() async {
        guard connectionConfig.isConfigured, !outbox.isEmpty else { return }
        do {
            let response = try await apiClient.syncOutbox(outbox, config: connectionConfig)
            pruneOutbox(handledIds: Set(response.syncedEventIds + response.skippedEventIds))
            lastSyncError = nil
            lastSyncedAt = Date()
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    private func pruneOutbox(handledIds: Set<String>) {
        guard !handledIds.isEmpty else { return }
        outbox.reviews.removeAll { handledIds.contains($0.clientEventId) }
        outbox.archives.removeAll { handledIds.contains($0.clientEventId) }
        outbox.reports.removeAll { handledIds.contains($0.clientEventId) }
        cacheStore.saveOutbox(outbox)
    }

    private func shouldAffectSchedule(for card: Card, mode: SessionMode) -> Bool {
        if mode == .quick {
            return card.isDue || card.stage == .new
        }
        return mode.affectsSchedule
    }

    private func enqueueReviewSyncIfNeeded(
        result: ExerciseResult,
        quality: Int,
        affectsSchedule: Bool,
        gradingSource: String
    ) {
        guard connectionConfig.useServerBackend, let wordId = result.exercise.card.serverId else {
            return
        }
        let deckServerId = decks.first(where: { $0.id == result.exercise.card.deckId })?.serverId
        let apiStatus: String = {
            switch result.status {
            case .correct: return "correct"
            case .fits: return "fits"
            case .almostCorrect: return "almost_correct"
            case .notQuite: return "not_quite"
            case .skipped: return "skipped"
            case .ungraded: return "ungraded"
            }
        }()
        let event = OutboxReviewEvent(
            clientEventId: result.clientEventId,
            wordId: wordId,
            deckId: deckServerId,
            exerciseType: result.exercise.type.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"),
            responseMode: result.exercise.type.isChoice ? "choice" : "free_text",
            answerLanguage: result.exercise.type.isChoice ? nil : result.exercise.answerLanguage.rawValue,
            prompt: result.exercise.promptMain,
            expectedAnswer: result.exercise.expectedAnswer,
            answer: result.learnerAnswer,
            status: apiStatus,
            quality: quality,
            affectsSchedule: affectsSchedule,
            gradingSource: gradingSource,
            graderFeedback: result.explanation,
            answeredAt: ISO8601DateFormatter().string(from: Date())
        )
        outbox.reviews.append(event)
        cacheStore.saveOutbox(outbox)

        if connectionConfig.isConfigured {
            Task { @MainActor in
                await self.flushOutboxOnly()
            }
        }
    }

    /// A right tap is light practice and moves nothing; a wrong one sends a studied word to relearning.
    func recordQuizAnswer(_ question: QuizQuestion, option: String, correct: Bool) {
        guard let index = cards.firstIndex(where: { $0.id == question.cardId }) else { return }
        let affectsSchedule = !correct && cards[index].stage != .new
        if affectsSchedule {
            cards[index].streak = 0
            cards[index].lapses += 1
            cards[index].ease = max(1.3, cards[index].ease - 0.2)
            cards[index].intervalDays = 0
            cards[index].stage = .relearning
            cards[index].isDue = true
        }
        guard connectionConfig.useServerBackend, let wordId = cards[index].serverId else { return }
        outbox.reviews.append(OutboxReviewEvent(
            clientEventId: "quiz-\(question.id)",
            wordId: wordId,
            deckId: decks.first { $0.id == cards[index].deckId }?.serverId,
            exerciseType: question.type,
            responseMode: "choice",
            answerLanguage: nil,
            prompt: question.prompt,
            expectedAnswer: question.answer,
            answer: option,
            status: correct ? "correct" : "not_quite",
            quality: correct ? 4 : 1,
            affectsSchedule: affectsSchedule,
            gradingSource: "deterministic",
            graderFeedback: nil,
            answeredAt: ISO8601DateFormatter().string(from: Date())
        ))
        cacheStore.saveOutbox(outbox)
        Task { @MainActor in await self.flushOutboxOnly() }
    }

    @MainActor
    private func runServerSemanticGrading(
        sessionId: UUID,
        exercise: Exercise,
        serverWordId: Int,
        answer: String
    ) async {
        let req = GradeSemanticRequestDTO(
            wordId: serverWordId,
            exerciseType: exercise.type.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"),
            prompt: exercise.promptMain,
            answerLanguage: exercise.answerLanguage.rawValue,
            options: exercise.options,
            hint: exercise.situationHint,
            responseMode: exercise.type.isChoice ? "choice" : "free_text",
            objective: "recall",
            answer: answer,
            expectedAnswer: exercise.expectedAnswer,
            visibleConstraints: exercise.type == .verbForm
                ? ["tense": exercise.grammarMetaPrimary, "person": exercise.grammarMetaSecondary].compactMapValues { $0 }
                : [:]
        )

        do {
            let graded = try await apiClient.gradeSemantic(req, config: connectionConfig)
            guard var live = activeSession,
                  live.id == sessionId,
                  live.currentExercise?.id == exercise.id,
                  live.currentResult == nil else {
                return
            }
            live.isCheckingAnswer = false
            live.duplicateSubmitNotice = nil

            let status: VerdictStatus = {
                switch graded.status {
                case "correct": return .correct
                case "fits": return .fits
                case "almost_correct": return .almostCorrect
                case "not_quite": return .notQuite
                default: return .ungraded
                }
            }()

            let affects = shouldAffectSchedule(for: exercise.card, mode: live.mode) && graded.quality > 0
            if affects {
                applyScheduleOutcome(for: exercise.card.id, quality: graded.quality, session: &live)
            } else if status == .fits {
                live.excludedCardIdsThisSession.insert(exercise.card.id)
                preferClozeCardIds.insert(exercise.card.id)
            } else if status == .ungraded {
                live.excludedCardIdsThisSession.insert(exercise.card.id)
            }

            switch status {
            case .correct, .fits: Haptics.success()
            case .almostCorrect, .ungraded: Haptics.warning()
            case .notQuite: Haptics.error()
            case .skipped: Haptics.light()
            }

            let scheduleNote: String? = {
                switch status {
                case .fits:
                    return "Your answer is counted and the task is done. The studied word keeps its current review date."
                case .ungraded:
                    return "No penalty · schedule unchanged"
                case .almostCorrect:
                    return "Schedule updated (quality 3 · smaller interval boost)"
                case .notQuite:
                    return "Reset to Relearning · returns in 10 minutes as multiple choice"
                case .correct:
                    return scheduleBadgeNote(for: exercise.card.id, mode: live.mode, cardWasEligible: exercise.card.isDue || exercise.card.stage == .new)
                case .skipped:
                    return nil
                }
            }()

            let result = ExerciseResult(
                clientEventId: "ios-\(UUID().uuidString)",
                exercise: exercise,
                status: status,
                learnerAnswer: answer,
                correctedAnswer: graded.correctedAnswer ?? exercise.expectedAnswer,
                explanation: graded.feedback,
                scheduleNote: scheduleNote,
                comparisonExpression: graded.comparisonExpression,
                contrastScript: nil,
                countedAsAssessed: graded.countedAsAssessed,
                countedAsCorrect: graded.countedAsCorrect,
                gradedLocally: false
            )
            enqueueReviewSyncIfNeeded(
                result: result,
                quality: affects ? graded.quality : 0,
                affectsSchedule: affects,
                gradingSource: graded.gradingSource ?? "tutor"
            )
            finalizeResult(result, in: live)
        } catch {
            // Network offline or AI unavailable -> non-punitive open fallback (Spec 7.6 & 16.3)
            guard var live = activeSession,
                  live.id == sessionId,
                  live.currentExercise?.id == exercise.id else { return }
            Haptics.warning()
            live.isCheckingAnswer = false
            live.gradingFailedAwaitingRetry = true
            live.pendingFailedAnswer = answer
            activeSession = live
            lastSyncError = error.localizedDescription
        }
    }

    private func applyBootstrap(_ dto: BootstrapResponseDTO, autoSelectPreferredDeck: Bool) {
        learnerName = dto.learner.name
        serverAIGradingAvailable = dto.learner.aiGradingAvailable
        serverTutorAvailable = dto.learner.tutorAvailable ?? true

        let mappedDecks: [Deck] = dto.decks.compactMap { d in
            let lang = LanguageCode(rawValue: d.language.lowercased()) ?? .de
            return Deck(
                id: ServerIDMapper.deckUUID(serverId: d.id),
                serverId: d.id,
                language: lang,
                name: d.name,
                subtitle: d.isArchive ? "Paused cards with history preserved" : "\(d.activeCount) active · \(d.dueCount) due · \(d.newCount) new",
                isArchive: d.isArchive
            )
        }

        let mappedCards: [Card] = dto.cards.map { c in
            let lang = LanguageCode(rawValue: c.language.lowercased()) ?? .de
            let kind = CardKind(serverValue: c.kind)
            let status: CardStatus = {
                switch c.status {
                case "needs_fix": return .needsFix
                case "archived": return .archived
                default: return .active
                }
            }()
            let stage: LearningStage = {
                switch c.stage {
                case "new": return .new
                case "relearning": return .relearning
                case "familiarisation": return .familiarisation
                case "consolidation": return .consolidation
                case "mastered": return .mastered
                default: return .new
                }
            }()
            let strip = c.verbStrip.map { VerbStrip(praesens: $0.praesens, perfekt: $0.perfekt, praeteritum: $0.praeteritum) }
            let forms = c.verbForms.map {
                VerbFormPromptData(tense: $0.tense, person: $0.person, expectedForm: $0.expectedForm, acceptedWithSubject: $0.acceptedWithSubject)
            }
            let cloze = c.cloze.map { ClozeData(sentenceWithBlank: $0.sentenceWithBlank, blankAnswer: $0.blankAnswer) }
            let phraseType = c.phraseType.flatMap { PhraseType(rawValue: $0) }

            return Card(
                id: ServerIDMapper.cardUUID(serverId: c.id),
                serverId: c.id,
                language: lang,
                deckId: ServerIDMapper.deckUUID(serverId: c.deckId),
                dictionaryForm: c.dictionaryForm,
                recallForm: c.recallForm,
                kind: kind,
                translation: c.translation,
                sense: c.sense,
                usageContext: c.usageContext,
                example: c.example,
                pronunciation: c.pronunciation,
                government: c.government,
                article: c.article,
                singularBare: c.singularBare,
                pluralFull: c.pluralFull,
                isPluralRecall: c.isPluralRecall,
                verbStrip: strip,
                verbForms: forms,
                cloze: cloze,
                phraseType: phraseType,
                acceptedAliases: c.acceptedAliases,
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: status,
                stage: stage,
                streak: c.streak,
                lapses: c.lapses,
                ease: c.ease,
                intervalDays: c.intervalDays,
                isDue: c.isDue
            )
        }

        if !mappedDecks.isEmpty {
            decks = mappedDecks
        }
        cards = mappedCards

        // Map server canonical statistics
        serverStatsOverall = dto.stats.overall
        var byDeckUUID: [UUID: StatsSnapshotDTO] = [:]
        for (deckIdStr, snap) in dto.stats.byDeck {
            if let intId = Int(deckIdStr) {
                byDeckUUID[ServerIDMapper.deckUUID(serverId: intId)] = snap
            }
        }
        serverStatsByDeck = byDeckUUID

        // Update 7-day chart & today stats for active languages from server canonical stats
        let isoDayFormatter = DateFormatter()
        isoDayFormatter.dateFormat = "yyyy-MM-dd"
        let shortDayFormatter = DateFormatter()
        shortDayFormatter.dateFormat = "EEE"

        let points: [DailyActivityPoint] = dto.stats.overall.dailyActivity.map { item in
            let label: String
            if let dt = isoDayFormatter.date(from: item.date) {
                label = shortDayFormatter.string(from: dt)
            } else {
                label = String(item.date.suffix(2))
            }
            return DailyActivityPoint(dayLabel: label, reviews: item.reviewAttempts, distinctCards: item.uniqueWords)
        }
        if !points.isEmpty {
            weeklyActivityByLanguage[.de] = points
        }
        todayReviewsDeltaByLanguage[.de] = dto.stats.overall.today.reviewAttempts
        todayDistinctByLanguage[.de] = dto.stats.overall.today.uniqueWords

        // Map open reports from server
        reports = dto.reports.map { r in
            let cat: ReportCategory = {
                switch r.category {
                case "card": return .cardError
                case "exercise": return .unclearQuestion
                case "grading": return .gradingAuto
                default: return .disagreeGrade
                }
            }()
            return ProblemReport(
                id: UUID(),
                language: .de,
                cardForm: r.lemma,
                category: cat,
                comment: r.reason.isEmpty ? nil : r.reason,
                createdAt: ISO8601DateFormatter().date(from: r.createdAt) ?? Date(),
                removedFromTraining: cat == .cardError
            )
        }

        // Auto-select the learner's B1.1 deck so training starts directly on B1.1!
        if autoSelectPreferredDeck {
            if let b11 = decks.first(where: { !$0.isArchive && $0.name.localizedCaseInsensitiveContains("b1.1") }) {
                activeLanguage = b11.language
                selectedDeckIdByLanguage[b11.language] = b11.id
            } else if let firstActive = decks.first(where: { !$0.isArchive }) {
                activeLanguage = firstActive.language
            }
        }
    }

    func showToast(_ message: String) {
        withAnimation(.snappy) {
            toastMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.8))
            if self.toastMessage == message {
                withAnimation(.snappy) {
                    self.toastMessage = nil
                }
            }
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
