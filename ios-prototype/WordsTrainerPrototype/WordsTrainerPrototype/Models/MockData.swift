import Foundation

enum MockData {
    // Stable Deck IDs
    static let deCoreDeckId = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    static let deWorkDeckId = UUID(uuidString: "11111111-1111-1111-1111-111111111102")!
    static let deArchiveDeckId = UUID(uuidString: "11111111-1111-1111-1111-111111111199")!

    static let enNuanceDeckId = UUID(uuidString: "22222222-2222-2222-2222-222222222201")!
    static let enIdiomsDeckId = UUID(uuidString: "22222222-2222-2222-2222-222222222202")!
    static let enArchiveDeckId = UUID(uuidString: "22222222-2222-2222-2222-222222222299")!

    static let esBasicsDeckId = UUID(uuidString: "33333333-3333-3333-3333-333333333301")!
    static let esTravelDeckId = UUID(uuidString: "33333333-3333-3333-3333-333333333302")!
    static let esArchiveDeckId = UUID(uuidString: "33333333-3333-3333-3333-333333333399")!

    static func makeDecks() -> [Deck] {
        [
            // German (B1)
            Deck(id: deCoreDeckId, language: .de, name: "Everyday B1", subtitle: "Nouns, verbs & core nuances", isArchive: false),
            Deck(id: deWorkDeckId, language: .de, name: "Work & Tech", subtitle: "Meetings, arguments, government", isArchive: false),
            Deck(id: deArchiveDeckId, language: .de, name: "Archive", subtitle: "Paused cards with history preserved", isArchive: true),

            // English (B2)
            Deck(id: enNuanceDeckId, language: .en, name: "Precision & Nuance", subtitle: "Academic & professional register", isArchive: false),
            Deck(id: enIdiomsDeckId, language: .en, name: "Phrases & Idioms", subtitle: "Fixed expressions & collocations", isArchive: false),
            Deck(id: enArchiveDeckId, language: .en, name: "Archive", subtitle: "Paused cards with history preserved", isArchive: true),

            // Spanish (A1)
            Deck(id: esBasicsDeckId, language: .es, name: "First 200 Words", subtitle: "Core verbs & everyday nouns", isArchive: false),
            Deck(id: esTravelDeckId, language: .es, name: "Café & Street", subtitle: "Short survival phrases", isArchive: false),
            Deck(id: esArchiveDeckId, language: .es, name: "Archive", subtitle: "Paused cards with history preserved", isArchive: true)
        ]
    }

    // MARK: - Contrast Scripts

    static let deZugaenglichContrast = ContrastScript(
        language: .de,
        lesson: ContrastLesson(
            firstExpression: "zugänglich",
            secondExpression: "verfügbar",
            firstSummary: "Emphasizes access or openness (physically reachable, understandable, or open to people).",
            secondSummary: "Emphasizes availability or readiness for use (in stock, free in a schedule, ready to download).",
            firstExample: "Das Museum ist auch für Rollstuhlfahrer gut zugänglich.",
            secondExample: "Die neue Version ist ab Montag im App Store verfügbar."
        ),
        questions: [
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Meaning",
                situation: "You want to say that an old mountain chapel is easy to reach on foot.",
                sentenceWithGap: "Die kleine Kapelle ist zu Fuß leicht ___.",
                correctChoice: .onlyFirst,
                firstReason: "zugänglich fits physical access and reachability.",
                secondReason: "verfügbar means available for use/booking, not physically reachable.",
                fullExamples: ["Die kleine Kapelle ist zu Fuß leicht zugänglich."]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Meaning",
                situation: "Checking whether a meeting room is free at 14:00.",
                sentenceWithGap: "Ist Raum 3 um 14 Uhr noch ___?",
                correctChoice: .onlySecond,
                firstReason: "zugänglich would mean unlocked or physically accessible, not free to book.",
                secondReason: "verfügbar is the natural word for room or time-slot availability.",
                fullExamples: ["Ist Raum 3 um 14 Uhr noch verfügbar?"]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Meaning",
                situation: "A public PDF report can be opened by anyone on the website.",
                sentenceWithGap: "Das Dokument ist online ___.",
                correctChoice: .bothFit,
                firstReason: "zugänglich highlights that anyone can access and read it.",
                secondReason: "verfügbar highlights that it is posted and ready to use.",
                fullExamples: [
                    "Das Dokument ist online zugänglich.",
                    "Das Dokument ist online verfügbar."
                ]
            )
        ]
    )

    static let enMitigateContrast = ContrastScript(
        language: .en,
        lesson: ContrastLesson(
            firstExpression: "mitigate",
            secondExpression: "reduce",
            firstSummary: "Used specifically for making something harmful, severe, or painful less intense (risk, damage, impact).",
            secondSummary: "General verb for making any quantity, size, price, or amount smaller.",
            firstExample: "Backups help mitigate the impact of a hardware failure.",
            secondExample: "We need to reduce our monthly cloud bill by 20%."
        ),
        questions: [
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Collocation",
                situation: "You are talking about lowering the retail price of a subscription.",
                sentenceWithGap: "They decided to ___ the price before launch.",
                correctChoice: .onlySecond,
                firstReason: "mitigate is not used with neutral quantities like price.",
                secondReason: "reduce collocates naturally with price, cost, or weight.",
                fullExamples: ["They decided to reduce the price before launch."]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Register & Meaning",
                situation: "Explaining how guardrails soften the severity of a security breach.",
                sentenceWithGap: "Rate limiting can ___ the severity of an attack.",
                correctChoice: .onlyFirst,
                firstReason: "mitigate fits softening severity or harm cleanly.",
                secondReason: "reduce severity is less idiomatic than mitigate severity in formal tech writing.",
                fullExamples: ["Rate limiting can mitigate the severity of an attack."]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Meaning",
                situation: "Talking about lowering project risk before a major release.",
                sentenceWithGap: "Automated tests help ___ the risk of regressions.",
                correctChoice: .bothFit,
                firstReason: "mitigate risk is classic risk-management phrasing.",
                secondReason: "reduce risk is equally natural and slightly more direct.",
                fullExamples: [
                    "Automated tests help mitigate the risk of regressions.",
                    "Automated tests help reduce the risk of regressions."
                ]
            )
        ]
    )

    static let esEntenderContrast = ContrastScript(
        language: .es,
        lesson: ContrastLesson(
            firstExpression: "entender",
            secondExpression: "comprender",
            firstSummary: "Everyday verb for understanding speech, words, or how something works.",
            secondSummary: "Slightly deeper or more empathetic: grasping feelings, complex ideas, or a situation.",
            firstExample: "No entiendo esta palabra.",
            secondExample: "Comprendo perfectamente cómo te sientes."
        ),
        questions: [
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Register",
                situation: "Asking a waiter to repeat because you didn't catch a word.",
                sentenceWithGap: "Perdón, no ___ bien la última palabra.",
                correctChoice: .onlyFirst,
                firstReason: "entender is natural for hearing/catching words in speech.",
                secondReason: "comprender sounds overly formal for catching a single spoken word.",
                fullExamples: ["Perdón, no entiendo bien la última palabra."]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Meaning",
                situation: "Telling a friend you truly empathize with their tough decision.",
                sentenceWithGap: "___ perfectamente por qué decidiste cambiar de trabajo.",
                correctChoice: .bothFit,
                firstReason: "entender works warmly in everyday conversation.",
                secondReason: "comprender adds a slightly deeper note of empathy.",
                fullExamples: [
                    "Entiendo perfectamente por qué decidiste cambiar de trabajo.",
                    "Comprendo perfectamente por qué decidiste cambiar de trabajo."
                ]
            ),
            ContrastQuestion(
                id: UUID(),
                focusDimension: "Usage",
                situation: "Saying you don't understand the grammar rule yet.",
                sentenceWithGap: "Todavía no ___ esta regla.",
                correctChoice: .bothFit,
                firstReason: "entender is the most common everyday choice.",
                secondReason: "comprender also fits grasping a rule or concept.",
                fullExamples: [
                    "Todavía no entiendo esta regla.",
                    "Todavía no comprendo esta regla."
                ]
            )
        ]
    )

    // MARK: - Cards

    static func makeCards() -> [Card] {
        [
            // ================= GERMAN (B1 — Reference Grammar Pack) =================
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "zugänglich",
                recallForm: nil,
                kind: .other,
                translation: "доступный",
                sense: "доступный (для входа, понимания или использования)",
                usageContext: "О документе, месте или объяснении, к которому легко получить доступ",
                example: "Die Ergebnisse sind für alle Mitarbeiter online zugänglich.",
                pronunciation: "[ˈtsuːɡɛŋlɪç]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "Die Ergebnisse sind für alle Mitarbeiter online ___.",
                    blankAnswer: "zugänglich"
                ),
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [
                    "verfügbar": SynonymHint(
                        explanation: "«verfügbar» означает «имеющийся в наличии / свободный», тогда как «zugänglich» подчёркивает открытость и доступность для людей.",
                        contrastPair: deZugaenglichContrast
                    ),
                    "verfuegbar": SynonymHint(
                        explanation: "«verfügbar» означает «имеющийся в наличии / свободный», тогда как «zugänglich» подчёркивает открытость и доступность для людей.",
                        contrastPair: deZugaenglichContrast
                    )
                ],
                demoTypoHint: nil,
                status: .active,
                stage: .familiarisation,
                streak: 2,
                lapses: 0,
                ease: 2.5,
                intervalDays: 3,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "grundsätzlich",
                recallForm: nil,
                kind: .other,
                translation: "принципиально, в целом",
                sense: "в принципе, по сути (с возможными оговорками)",
                usageContext: "Вы согласны с идеей в целом, но хотите обсудить детали",
                example: "Ich bin grundsätzlich einverstanden, aber wir müssen den Zeitplan prüfen.",
                pronunciation: "[ˈɡʁʊntˌzɛtslɪç]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "Ich bin ___ einverstanden, aber wir müssen den Zeitplan prüfen.",
                    blankAnswer: "grundsätzlich"
                ),
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [
                    "im prinzip": SynonymHint(
                        explanation: "«im Prinzip» отлично подходит по смыслу и чуть разговорнее; «grundsätzlich» звучит немного точнее в деловой речи.",
                        contrastPair: deZugaenglichContrast
                    )
                ],
                demoTypoHint: TypoHint(
                    triggerInput: "gründsätzlich",
                    note: "Written with u, no umlaut (grund-, not gründ-)."
                ),
                status: .active,
                stage: .consolidation,
                streak: 3,
                lapses: 0,
                ease: 2.6,
                intervalDays: 8,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deWorkDeckId,
                dictionaryForm: "beeinflussen",
                recallForm: nil,
                kind: .verbWithGovernment,
                translation: "влиять (на кого-то / что-то)",
                sense: "оказывать влияние на решение или результат",
                usageContext: "О факторе, который меняет итоговый выбор (прямое управление, без предлога)",
                example: "Das Wetter beeinflusst unsere Pläne für das Wochenende.",
                pronunciation: "[bəˈʔaɪ̯nflʊsn̩]",
                government: "Akk (no preposition)",
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: VerbStrip(praesens: "beeinflusst", perfekt: "hat beeinflusst", praeteritum: "beeinflusste"),
                verbForms: [
                    VerbFormPromptData(
                        tense: "Perfekt",
                        person: "er/sie/es",
                        expectedForm: "hat beeinflusst",
                        acceptedWithSubject: ["er hat beeinflusst", "sie hat beeinflusst", "es hat beeinflusst"]
                    ),
                    VerbFormPromptData(
                        tense: "Präteritum",
                        person: "ich",
                        expectedForm: "beeinflusste",
                        acceptedWithSubject: ["ich beeinflusste"]
                    )
                ],
                cloze: ClozeData(
                    sentenceWithBlank: "Das Wetter ___ unsere Pläne für das Wochenende.",
                    blankAnswer: "beeinflusst"
                ),
                phraseType: nil,
                acceptedAliases: [
                    "beeinflussen akk",
                    "beeinflussen akkusativ",
                    "jemanden beeinflussen",
                    "etwas beeinflussen",
                    "beeinflussen jemanden",
                    "beeinflussen etwas"
                ],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 4,
                lapses: 1,
                ease: 2.4,
                intervalDays: 10,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "die Entscheidung",
                recallForm: nil,
                kind: .noun,
                translation: "решение (выбор)",
                sense: "окончательный выбор после обдумывания",
                usageContext: "Когда вы наконец определились с предложением о работе",
                example: "Die Entscheidung fiel mir am Anfang nicht leicht.",
                pronunciation: "[diː ɛntˈʃaɪ̯dʊŋ]",
                government: nil,
                article: "die",
                singularBare: "Entscheidung",
                pluralFull: "die Entscheidungen",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil, // Never noun cloze (Spec 5.1)
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .mastered,
                streak: 5,
                lapses: 0,
                ease: 2.6,
                intervalDays: 22,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "der Vertrag",
                recallForm: nil,
                kind: .noun,
                translation: "договор, контракт",
                sense: "официальное письменное соглашение",
                usageContext: "Подписание контракта на аренду квартиры или работу",
                example: "Wir haben den Vertrag gestern unterschrieben.",
                pronunciation: "[deːɐ̯ fɛɐ̯ˈtʁaːk]",
                government: nil,
                article: "der",
                singularBare: "Vertrag",
                pluralFull: "die Verträge",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil, // Never noun cloze (Spec 5.1)
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .mastered,
                streak: 6,
                lapses: 0,
                ease: 2.7,
                intervalDays: 26,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "schweigen",
                recallForm: nil,
                kind: .verb,
                translation: "молчать",
                sense: "намеренно ничего не говорить в ответ",
                usageContext: "На неудобный вопрос собеседник просто промолчал",
                example: "Er schweigt dazu.",
                pronunciation: "[ˈʃvaɪ̯ɡn̩]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: VerbStrip(praesens: "schweigt", perfekt: "hat geschwiegen", praeteritum: "schwieg"),
                verbForms: [
                    VerbFormPromptData(
                        tense: "Präteritum",
                        person: "er/sie/es",
                        expectedForm: "schwieg",
                        acceptedWithSubject: ["er schwieg", "sie schwieg", "es schwieg"]
                    ),
                    VerbFormPromptData(
                        tense: "Perfekt",
                        person: "wir",
                        expectedForm: "haben geschwiegen",
                        acceptedWithSubject: ["wir haben geschwiegen"]
                    )
                ],
                cloze: ClozeData(
                    sentenceWithBlank: "Er ___ dazu.",
                    blankAnswer: "schweigt"
                ),
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 3,
                lapses: 0,
                ease: 2.5,
                intervalDays: 7,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deWorkDeckId,
                dictionaryForm: "auf den Punkt bringen",
                recallForm: nil,
                kind: .phrase,
                translation: "сформулировать коротко и точно",
                sense: "выразить самую суть без лишних слов",
                usageContext: "Коллега одним предложением подытожил длинный спор",
                example: "Sie konnte das Problem perfekt auf den Punkt bringen.",
                pronunciation: "[aʊ̯f deːn pʊŋkt ˈbʁɪŋən]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "Sie konnte das Problem perfekt ___.",
                    blankAnswer: "auf den Punkt bringen"
                ),
                phraseType: .fixed,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 4,
                lapses: 0,
                ease: 2.6,
                intervalDays: 11,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "der Einfluss",
                recallForm: nil,
                kind: .noun,
                translation: "влияние",
                sense: "воздействие на людей или события",
                usageContext: "Когда говорите, что ментор сильно повлиял на вашу карьеру",
                example: "Sein Rat hatte großen Einfluss auf meine Entscheidung.",
                pronunciation: "[deːɐ̯ ˈaɪ̯nflʊs]",
                government: "auf + Akk",
                article: "der",
                singularBare: "Einfluss",
                pluralFull: "die Einflüsse",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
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
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deWorkDeckId,
                dictionaryForm: "denken an Akk",
                recallForm: nil,
                kind: .verbWithGovernment,
                translation: "думать о (ком-то / чём-то)",
                sense: "вспоминать или держать в уме важную задачу",
                usageContext: "Напомнить коллеге не забыть про дедлайн",
                example: "Denk bitte an den Termin morgen früh!",
                pronunciation: "[ˈdɛŋkn̩ an]",
                government: "an + Akk",
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: VerbStrip(praesens: "denkt", perfekt: "hat gedacht", praeteritum: "dachte"),
                verbForms: [
                    VerbFormPromptData(
                        tense: "Perfekt",
                        person: "ich",
                        expectedForm: "habe gedacht",
                        acceptedWithSubject: ["ich habe gedacht"]
                    )
                ],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: ["denken an + akk", "denken an akkusativ"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .mastered,
                streak: 6,
                lapses: 0,
                ease: 2.7,
                intervalDays: 24,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deCoreDeckId,
                dictionaryForm: "die Ballaststoffe",
                recallForm: "die Ballaststoffe",
                kind: .noun,
                translation: "клетчатка",
                sense: "пищевые волокна (обычно во множественном числе)",
                usageContext: "Разговор о здоровом питании и овощах",
                example: "Vollkornbrot enthält viele Ballaststoffe.",
                pronunciation: "[diː baˈlastʃtɔfə]",
                government: nil,
                article: "der",
                singularBare: "Ballaststoff",
                pluralFull: "die Ballaststoffe",
                isPluralRecall: true,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .familiarisation,
                streak: 1,
                lapses: 0,
                ease: 2.5,
                intervalDays: 1,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deWorkDeckId,
                dictionaryForm: "sich verlassen auf Akk",
                recallForm: nil,
                kind: .verbWithGovernment,
                translation: "полагаться на",
                sense: "доверять кому-то, быть уверенным в поддержке",
                usageContext: "Вы уверяете команду, что задачу точно закроете вовремя",
                example: "Du kannst dich voll auf mich verlassen.",
                pronunciation: "[zɪç fɛɐ̯ˈlasn̩ aʊ̯f]",
                government: "auf + Akk",
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: VerbStrip(praesens: "verlässt sich", perfekt: "hat sich verlassen", praeteritum: "verließ sich"),
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: ["verlassen sich auf akk", "sich verlassen auf + akk"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .relearning,
                streak: 0,
                lapses: 2,
                ease: 2.1,
                intervalDays: 0,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .de,
                deckId: deArchiveDeckId,
                dictionaryForm: "die Praxis",
                recallForm: nil,
                kind: .noun,
                translation: "практика / врачебный кабинет",
                sense: "применение на практике",
                usageContext: "Противопоставление теории и реальной работы",
                example: "In der Praxis funktioniert das etwas anders.",
                pronunciation: "[diː ˈpʁaksɪs]",
                government: nil,
                article: "die",
                singularBare: "Praxis",
                pluralFull: "die Praxen",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .archived,
                stage: .mastered,
                streak: 7,
                lapses: 0,
                ease: 2.8,
                intervalDays: 42,
                isDue: false
            ),

            // ================= ENGLISH (B2 — Upper-Intermediate, Nuance & Idioms) =================
            Card(
                id: UUID(),
                language: .en,
                deckId: enNuanceDeckId,
                dictionaryForm: "mitigate",
                recallForm: nil,
                kind: .verb,
                translation: "смягчать (риск, ущерб)",
                sense: "уменьшать серьёзность негативных последствий или риска",
                usageContext: "На планировании релиза вы объясняете, как снизить ущерб от сбоя",
                example: "Feature flags help us mitigate the risk of a bad rollout.",
                pronunciation: "/ˈmɪt.ɪ.ɡeɪt/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "Feature flags help us ___ the risk of a bad rollout.",
                    blankAnswer: "mitigate"
                ),
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [
                    "reduce": SynonymHint(
                        explanation: "«reduce» подходит по смыслу и звучит проще; «mitigate» точнее передаёт смягчение именно вреда или риска.",
                        contrastPair: enMitigateContrast
                    ),
                    "lessen": SynonymHint(
                        explanation: "«lessen» верно передаёт идею уменьшения, а «mitigate» — стандартный деловой глагол для рисков.",
                        contrastPair: enMitigateContrast
                    )
                ],
                demoTypoHint: TypoHint(
                    triggerInput: "mittigate",
                    note: "Single 't': mitigate, not mittigate."
                ),
                status: .active,
                stage: .consolidation,
                streak: 4,
                lapses: 0,
                ease: 2.6,
                intervalDays: 12,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .en,
                deckId: enIdiomsDeckId,
                dictionaryForm: "make ends meet",
                recallForm: nil,
                kind: .phrase,
                translation: "сводить концы с концами",
                sense: "едва хватать денег на базовые расходы",
                usageContext: "Рассказываете про студенческие годы с очень скромным бюджетом",
                example: "During my first year abroad, I worked evenings just to make ends meet.",
                pronunciation: "/meɪk endz miːt/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "During my first year abroad, I worked evenings just to ___.",
                    blankAnswer: "make ends meet"
                ),
                phraseType: .fixed,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .mastered,
                streak: 5,
                lapses: 0,
                ease: 2.7,
                intervalDays: 23,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .en,
                deckId: enIdiomsDeckId,
                dictionaryForm: "in hindsight",
                recallForm: nil,
                kind: .phrase,
                translation: "оглядываясь назад, задним умом",
                sense: "понимая ситуацию уже после того, как всё произошло",
                usageContext: "На ретроспективе признаёте, что проблема была очевидна уже позже",
                example: "In hindsight, we should have prototyped the flow earlier.",
                pronunciation: "/ɪn ˈhaɪnd.saɪt/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "___, we should have prototyped the flow earlier.",
                    blankAnswer: "In hindsight"
                ),
                phraseType: .fixed,
                acceptedAliases: ["in hindsight"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 3,
                lapses: 0,
                ease: 2.5,
                intervalDays: 8,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .en,
                deckId: enIdiomsDeckId,
                dictionaryForm: "take ... for granted",
                recallForm: nil,
                kind: .phrase,
                translation: "принимать как должное",
                sense: "не ценить что-то привычное, пока не потеряешь",
                usageContext: "Вы поняли, как важно быстрое интернет-соединение, только в поездке",
                example: "It is easy to take reliable public transport for granted.",
                pronunciation: "/teɪk ... fər ˈɡrɑːn.tɪd/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: .frame,
                acceptedAliases: ["take for granted", "take something for granted"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 3,
                lapses: 1,
                ease: 2.4,
                intervalDays: 7,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .en,
                deckId: enNuanceDeckId,
                dictionaryForm: "trade-off",
                recallForm: nil,
                kind: .noun,
                translation: "компромисс (выбор между плюсами)",
                sense: "баланс между двумя желаемыми качествами, когда улучшение одного ухудшает другое",
                usageContext: "Обсуждение скорости работы приложения против расхода батареи",
                example: "There is always a trade-off between simplicity and flexibility.",
                pronunciation: "/ˈtreɪd.ɒf/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: ["tradeoff"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .familiarisation,
                streak: 2,
                lapses: 0,
                ease: 2.5,
                intervalDays: 3,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .en,
                deckId: enNuanceDeckId,
                dictionaryForm: "bottleneck",
                recallForm: nil,
                kind: .noun,
                translation: "узкое место",
                sense: "этап процесса, который замедляет всю систему",
                usageContext: "Поиск причины, почему сборка проекта занимает 20 минут",
                example: "Manual QA became the main bottleneck before every release.",
                pronunciation: "/ˈbɒt.əl.nek/",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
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
            ),

            // ================= SPANISH (A1 — Beginner Foundations) =================
            Card(
                id: UUID(),
                language: .es,
                deckId: esBasicsDeckId,
                dictionaryForm: "entender",
                recallForm: nil,
                kind: .verb,
                translation: "понимать",
                sense: "понимать речь, слова или смысл фразы",
                usageContext: "Когда вы говорите, что понимаете собеседника",
                example: "No entiendo esta palabra, ¿puedes repetir?",
                pronunciation: "[en.tenˈdeɾ]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: [],
                demoSynonyms: [
                    "comprender": SynonymHint(
                        explanation: "«comprender» тоже верно, но в живой речи для слов и фраз чаще говорят «entender».",
                        contrastPair: esEntenderContrast
                    )
                ],
                demoTypoHint: nil,
                status: .active,
                stage: .familiarisation,
                streak: 1,
                lapses: 0,
                ease: 2.5,
                intervalDays: 1,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .es,
                deckId: esBasicsDeckId,
                dictionaryForm: "la estación",
                recallForm: nil,
                kind: .noun,
                translation: "станция / вокзал",
                sense: "железнодорожная станция или станция метро",
                usageContext: "Спрашиваете дорогу к ближайшему метро",
                example: "¿Dónde está la estación de metro más cercana?",
                pronunciation: "[la es.taˈθjon]",
                government: nil,
                article: "la",
                singularBare: "estación",
                pluralFull: "las estaciones",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
                acceptedAliases: ["la estacion"],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .new,
                streak: 0,
                lapses: 0,
                ease: 2.5,
                intervalDays: 0,
                isDue: false
            ),
            Card(
                id: UUID(),
                language: .es,
                deckId: esTravelDeckId,
                dictionaryForm: "la cuenta",
                recallForm: nil,
                kind: .noun,
                translation: "счёт (в кафе)",
                sense: "чек к оплате в ресторане или кафе",
                usageContext: "Вы закончили ужин и просите официанта принести счёт",
                example: "¿Nos trae la cuenta, por favor?",
                pronunciation: "[la ˈkwen.ta]",
                government: nil,
                article: "la",
                singularBare: "cuenta",
                pluralFull: "las cuentas",
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: nil,
                phraseType: nil,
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
            ),
            Card(
                id: UUID(),
                language: .es,
                deckId: esTravelDeckId,
                dictionaryForm: "de vez en cuando",
                recallForm: nil,
                kind: .phrase,
                translation: "время от времени",
                sense: "иногда, не регулярно",
                usageContext: "Говорите, что изредка готовите дома испанскую еду",
                example: "De vez en cuando cocino tortilla española.",
                pronunciation: "[de βeθ en ˈkwan.do]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "___ cocino tortilla española.",
                    blankAnswer: "De vez en cuando"
                ),
                phraseType: .fixed,
                acceptedAliases: [],
                demoSynonyms: [:],
                demoTypoHint: nil,
                status: .active,
                stage: .consolidation,
                streak: 3,
                lapses: 0,
                ease: 2.5,
                intervalDays: 7,
                isDue: true
            ),
            Card(
                id: UUID(),
                language: .es,
                deckId: esBasicsDeckId,
                dictionaryForm: "despacio",
                recallForm: nil,
                kind: .other,
                translation: "медленно",
                sense: "в спокойном, небыстром темпе (например, о речи)",
                usageContext: "Просите собеседника говорить помедленнее",
                example: "¿Puedes hablar un poco más despacio?",
                pronunciation: "[desˈpa.θjo]",
                government: nil,
                article: nil,
                singularBare: nil,
                pluralFull: nil,
                isPluralRecall: false,
                verbStrip: nil,
                verbForms: [],
                cloze: ClozeData(
                    sentenceWithBlank: "¿Puedes hablar un poco más ___?",
                    blankAnswer: "despacio"
                ),
                phraseType: nil,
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
        ]
    }

    // MARK: - Context Practice Scripts

    static func makeContextExercises(for cards: [Card]) -> [LanguageCode: [ContextExercise]] {
        let deCard = cards.first { $0.language == .de }!
        let enCard = cards.first { $0.language == .en }!
        let esCard = cards.first { $0.language == .es }!

        return [
            .de: [
                ContextExercise(
                    id: UUID(),
                    language: .de,
                    sourceCard: deCard,
                    settingTag: "Work chat · B1",
                    situation: "Коллега спрашивает, могут ли внешние партнёры открыть вашу презентацию по ссылке.",
                    task: "Напишите короткий ответ по-немецки: презентация открыта для всех, но вносить правки нельзя.",
                    referenceAnswer: "Die Präsentation ist für alle zugänglich, aber man kann sie nicht bearbeiten.",
                    naturalNote: "Any clear wording works here (e.g., mit «zugänglich», «offen» oder «einsehbar»)."
                ),
                ContextExercise(
                    id: UUID(),
                    language: .de,
                    sourceCard: deCard,
                    settingTag: "Planning · B1",
                    situation: "Вы в целом согласны с новым предложением команды, но хотите уточнить сроки.",
                    task: "Скажите по-немецки, что в принципе вы за, просто нужно проверить дедлайн.",
                    referenceAnswer: "Grundsätzlich bin ich dafür, wir sollten nur noch die Frist prüfen.",
                    naturalNote: "Both «grundsätzlich» and «im Prinzip» are completely natural in this situation."
                )
            ],
            .en: [
                ContextExercise(
                    id: UUID(),
                    language: .en,
                    sourceCard: enCard,
                    settingTag: "Architecture review · B2",
                    situation: "A teammate asks why you want to roll out the new database migration in small batches.",
                    task: "Reply in English in 1–2 sentences: you want to limit the blast radius if anything fails.",
                    referenceAnswer: "Rolling it out gradually helps mitigate the risk if an unexpected edge case shows up.",
                    naturalNote: "Free production: any idiomatic answer explaining risk reduction is accepted."
                ),
                ContextExercise(
                    id: UUID(),
                    language: .en,
                    sourceCard: enCard,
                    settingTag: "Product trade-off · B2",
                    situation: "A stakeholder wants instant offline sync AND zero extra battery drain.",
                    task: "Explain politely in English that there is a balance to choose between the two.",
                    referenceAnswer: "There is a clear trade-off between instant background sync and battery life.",
                    naturalNote: "Words like «trade-off», «balance», or «compromise» all work well here."
                )
            ],
            .es: [
                ContextExercise(
                    id: UUID(),
                    language: .es,
                    sourceCard: esCard,
                    settingTag: "Café · A1",
                    situation: "Официант в Мадриде говорит слишком быстро, и вы не расслышали блюдо дня.",
                    task: "Вежливо попросите по-испански говорить чуть медленнее, потому что вы ещё не всё понимаете.",
                    referenceAnswer: "Perdón, ¿puedes hablar más despacio? Todavía no entiendo todo.",
                    naturalNote: "Keep it short and polite — A1 context tasks focus on simple survival replies."
                )
            ]
        ]
    }

    // MARK: - Tutor Initial Messages & Proposals

    static func makeTutorMessages() -> [LanguageCode: [TutorMessage]] {
        let deProposal = CardProposal(
            id: UUID(),
            language: .de,
            targetDeckName: "Work & Tech",
            items: [
                ProposedCardItem(
                    id: UUID(),
                    dictionaryForm: "abstimmen mit Dat",
                    kind: .verbWithGovernment,
                    translation: "согласовывать с",
                    sense: "координировать решение или план с коллегой",
                    usageContext: "Перед отправкой клиенту нужно согласовать текст с дизайнером",
                    government: "mit + Dat",
                    example: "Ich stimme den Entwurf morgen mit dem Team ab.",
                    pronunciation: "[ˈapʃtɪmən]",
                    warning: nil,
                    alreadyExists: false
                ),
                ProposedCardItem(
                    id: UUID(),
                    dictionaryForm: "der Aufwand",
                    kind: .noun,
                    translation: "затраты (времени / усилий)",
                    sense: "объём усилий или ресурсов, нужный для задачи",
                    usageContext: "Оцениваете, стоит ли фича затраченного времени",
                    government: nil,
                    example: "Der Aufwand für diese Änderung ist überschaubar.",
                    pronunciation: "[deːɐ̯ ˈaʊ̯fvant]",
                    warning: "Singular-only in everyday use; plural omitted intentionally.",
                    alreadyExists: false
                ),
                ProposedCardItem(
                    id: UUID(),
                    dictionaryForm: "beeinflussen",
                    kind: .verbWithGovernment,
                    translation: "влиять",
                    sense: "оказывать влияние на решение",
                    usageContext: "Уже есть в колоде Work & Tech",
                    government: "Akk (no preposition)",
                    example: "Das Wetter beeinflusst unsere Pläne.",
                    pronunciation: "[bəˈʔaɪ̯nflʊsn̩]",
                    warning: "Already exists in Work & Tech — will be skipped on Add.",
                    alreadyExists: true
                )
            ],
            resolution: .pending,
            outcomeSummary: nil
        )

        let enProposal = CardProposal(
            id: UUID(),
            language: .en,
            targetDeckName: "Precision & Nuance",
            items: [
                ProposedCardItem(
                    id: UUID(),
                    dictionaryForm: "caveat",
                    kind: .noun,
                    translation: "оговорка, важное условие",
                    sense: "предупреждение или ограничение, которое нужно учесть",
                    usageContext: "Вы соглашаетесь на решение, добавив одно важное условие",
                    government: nil,
                    example: "We can ship on Friday, with one caveat: telemetry stays basic.",
                    pronunciation: "/ˈkæv.i.æt/",
                    warning: nil,
                    alreadyExists: false
                )
            ],
            resolution: .pending,
            outcomeSummary: nil
        )

        return [
            .de: [
                TutorMessage(
                    id: UUID(),
                    language: .de,
                    isLearner: false,
                    text: "Hi! Your German (B1) queue has due cards in Everyday B1 and Work & Tech. Ask about nuances, grammar, or request new cards anytime.",
                    timestamp: Date().addingTimeInterval(-3600),
                    contextTag: nil,
                    proposal: nil
                ),
                TutorMessage(
                    id: UUID(),
                    language: .de,
                    isLearner: true,
                    text: "Can you suggest 2–3 useful German words for estimating effort and aligning with a team?",
                    timestamp: Date().addingTimeInterval(-1800),
                    contextTag: nil,
                    proposal: nil
                ),
                TutorMessage(
                    id: UUID(),
                    language: .de,
                    isLearner: false,
                    text: "Here is a validated proposal for **Work & Tech**. Nothing is saved until you tap Add.",
                    timestamp: Date().addingTimeInterval(-1780),
                    contextTag: "Card proposal",
                    proposal: deProposal
                )
            ],
            .en: [
                TutorMessage(
                    id: UUID(),
                    language: .en,
                    isLearner: false,
                    text: "Your English (B2) workspace focuses on precision, collocations, and free production. Ask me to unpack a nuance or propose a B2 card.",
                    timestamp: Date().addingTimeInterval(-4200),
                    contextTag: nil,
                    proposal: enProposal
                )
            ],
            .es: [
                TutorMessage(
                    id: UUID(),
                    language: .es,
                    isLearner: false,
                    text: "¡Hola! Since your Spanish is A1, we keep explanations short and focus on high-frequency words and pronunciation. Ask anything!",
                    timestamp: Date().addingTimeInterval(-5400),
                    contextTag: nil,
                    proposal: nil
                )
            ]
        ]
    }

    // MARK: - Reports, Reminders & Activity

    static func makeInitialReports() -> [ProblemReport] {
        [
            ProblemReport(
                id: UUID(),
                language: .de,
                cardForm: "sich verlassen auf Akk",
                category: .unclearQuestion,
                comment: "Situation hint could make it clearer that a reflexive verb is expected.",
                createdAt: Date().addingTimeInterval(-86400 * 2),
                removedFromTraining: false
            )
        ]
    }

    static func makePlannedReminders(for settings: ReminderSettings) -> [PlannedReminder] {
        guard settings.mode == .smart else { return [] }
        return [
            PlannedReminder(
                timeLabel: "10:30",
                dayLabel: "Today",
                previewText: "5 due German cards waiting — quick 3-minute recall check?",
                languageHint: .de
            ),
            PlannedReminder(
                timeLabel: "16:15",
                dayLabel: "Today",
                previewText: "Short Spanish A1 warm-up: 5 cards ready.",
                languageHint: .es
            ),
            PlannedReminder(
                timeLabel: "09:45",
                dayLabel: "Tomorrow",
                previewText: "English B2 nuance review — 5 due cards.",
                languageHint: .en
            )
        ]
    }

    static func makeWeeklyActivity(for language: LanguageCode) -> [DailyActivityPoint] {
        switch language {
        case .de:
            return [
                DailyActivityPoint(dayLabel: "Wed", reviews: 14, distinctCards: 11),
                DailyActivityPoint(dayLabel: "Thu", reviews: 9, distinctCards: 8),
                DailyActivityPoint(dayLabel: "Fri", reviews: 18, distinctCards: 15),
                DailyActivityPoint(dayLabel: "Sat", reviews: 6, distinctCards: 6),
                DailyActivityPoint(dayLabel: "Sun", reviews: 12, distinctCards: 10),
                DailyActivityPoint(dayLabel: "Mon", reviews: 21, distinctCards: 16),
                DailyActivityPoint(dayLabel: "Tue", reviews: 8, distinctCards: 7)
            ]
        case .en:
            return [
                DailyActivityPoint(dayLabel: "Wed", reviews: 8, distinctCards: 7),
                DailyActivityPoint(dayLabel: "Thu", reviews: 5, distinctCards: 5),
                DailyActivityPoint(dayLabel: "Fri", reviews: 11, distinctCards: 9),
                DailyActivityPoint(dayLabel: "Sat", reviews: 0, distinctCards: 0),
                DailyActivityPoint(dayLabel: "Sun", reviews: 9, distinctCards: 8),
                DailyActivityPoint(dayLabel: "Mon", reviews: 10, distinctCards: 9),
                DailyActivityPoint(dayLabel: "Tue", reviews: 6, distinctCards: 5)
            ]
        case .es:
            return [
                DailyActivityPoint(dayLabel: "Wed", reviews: 12, distinctCards: 9),
                DailyActivityPoint(dayLabel: "Thu", reviews: 15, distinctCards: 10),
                DailyActivityPoint(dayLabel: "Fri", reviews: 10, distinctCards: 8),
                DailyActivityPoint(dayLabel: "Sat", reviews: 14, distinctCards: 11),
                DailyActivityPoint(dayLabel: "Sun", reviews: 8, distinctCards: 7),
                DailyActivityPoint(dayLabel: "Mon", reviews: 16, distinctCards: 12),
                DailyActivityPoint(dayLabel: "Tue", reviews: 5, distinctCards: 4)
            ]
        }
    }
}
