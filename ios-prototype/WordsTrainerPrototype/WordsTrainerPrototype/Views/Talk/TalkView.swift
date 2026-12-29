import SwiftUI

struct TalkView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model: TalkModel
    @State private var askToLeave = false

    init(config: ServerConnectionConfig) {
        _model = State(initialValue: TalkModel(config: config))
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Talk")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", action: close)
                    }
                }
        }
        .tint(LanguageCode.de.accentColor)
        .interactiveDismissDisabled()
        .task { await model.load() }
        .confirmationDialog("End the call?", isPresented: $askToLeave, titleVisibility: .visible) {
            Button("End call", role: .destructive) { currentCall?.end() }
            Button("Keep talking", role: .cancel) {}
        }
    }

    private var currentCall: VoiceCall? {
        if case .calling(let call) = model.stage { return call }
        return nil
    }

    private func close() {
        if currentCall == nil {
            model.close()
            dismiss()
        } else {
            askToLeave = true
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .loading:
            ProgressView("Preparing your lesson…")
        case .checking:
            ProgressView("Checking what you said…")
        case .problem(let text):
            ContentUnavailableView {
                Label("Talk", systemImage: "waveform")
            } description: {
                Text(text)
            } actions: {
                Button("Try again") { Task { await model.load() } }.buttonStyle(.bordered)
                if model.canSkipResult {
                    Button("Continue without this result") { Task { await model.skipResult() } }
                }
            }
        case .recap:
            if let recap = model.plan?.recap { recapStep(recap) }
        case .words:
            if let plan = model.plan { TalkWordsStep(words: plan.words, next: model.showGoal) }
        case .goal:
            if let plan = model.plan { goalStep(plan) }
        case .calling(let call):
            TalkCallView(call: call, plan: model.plan)
                .onChange(of: call.state) { _, state in
                    if state == .ended { Task { await model.callEnded(call) } }
                }
        case .result(let result):
            TalkResultView(result: result) { dismiss() }
        case .tooShort:
            ContentUnavailableView {
                Label("That was a short one", systemImage: "waveform")
            } description: {
                Text("There wasn't enough to check. Say at least a few sentences next time.")
            } actions: {
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func recapStep(_ recap: TalkRecap) -> some View {
        TalkStep(title: "Last time", subtitle: "Fix what you said. Change only what is wrong.", button: "Next", action: model.showWords) {
            if !recap.better.isEmpty {
                Label(recap.better, systemImage: "hand.thumbsup").font(.subheadline)
            }
            ForEach(recap.corrections, id: \.self) { RepairCard(correction: $0) }
        }
    }

    private func goalStep(_ plan: TalkPlan) -> some View {
        TalkStep(
            title: "Your goal",
            subtitle: "Use each word in your own sentence, without help.",
            button: model.isStarting ? "Connecting…" : "Start call · \(model.minutesLeft) min",
            isEnabled: !model.isStarting,
            action: { Task { await model.startCall() } }
        ) {
            TalkSection("Situation") { Text(plan.mission) }
            TalkSection("Words") { Text(plan.words.map(\.form).joined(separator: "\n")) }
            TalkSection("Watch out for") { Text(plan.focus) }
            if model.microphoneDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AiLang needs the microphone for this. You can allow it in Settings.")
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: settings)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.orange)
            }
            Text("You talk to an AI voice from ElevenLabs. Your voice and this lesson are sent to it for the call.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct TalkStep<Content: View>: View {
    let title: String
    let subtitle: String
    let button: String
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: action) {
                Text(button).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isEnabled)
            .padding(16)
            .background(.bar)
        }
    }
}

private struct TalkSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }
}

/// Same words, whatever the capitals and punctuation. ä and ae count as different.
private func sameWords(_ a: String, _ b: String) -> Bool {
    func plain(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    return plain(a) == plain(b)
}

/// The learner's own sentence, to be put right by the learner.
private struct RepairCard: View {
    let correction: TalkCorrection
    @State private var text: String
    @State private var isRight: Bool?

    init(correction: TalkCorrection) {
        self.correction = correction
        _text = State(initialValue: correction.said)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let isRight {
                Label(correction.correct, systemImage: isRight ? "checkmark.circle.fill" : "arrow.turn.down.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isRight ? .green : .primary)
                if !isRight {
                    Text("You wrote: \(text)").font(.subheadline).foregroundStyle(.secondary)
                }
                Text(correction.why).font(.subheadline).foregroundStyle(.secondary)
            } else {
                AnswerField(placeholder: "Correct sentence", language: .de, text: $text, onSubmit: check)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Button("Check", action: check).buttonStyle(.bordered)
                    Button("Show answer") { isRight = false }.buttonStyle(.borderless)
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private func check() {
        let right = sameWords(text, correction.correct)
        right ? Haptics.success() : Haptics.warning()
        isRight = right
    }
}

private struct TalkWordsStep: View {
    let words: [TalkWord]
    let next: () -> Void
    @State private var index = 0
    @State private var answer = ""
    @State private var isRight: Bool?

    private var word: TalkWord { words[index] }
    private var isLast: Bool { index == words.count - 1 }

    var body: some View {
        TalkStep(
            title: "Today's words",
            subtitle: "Word \(index + 1) of \(words.count). You will need it in the call.",
            button: isRight == nil ? "Check" : isLast ? "See your goal" : "Next word",
            action: isRight == nil ? check : advance
        ) {
            TalkSection("In German") {
                Text(word.translation).font(.title3.weight(.semibold))
                if let isRight {
                    Label(word.form, systemImage: isRight ? "checkmark.circle.fill" : "arrow.turn.down.right")
                        .font(.title3.bold())
                        .foregroundStyle(isRight ? .green : .primary)
                    if !word.example.isEmpty {
                        Text(word.example).foregroundStyle(.secondary)
                    }
                    Text("Say your own sentence with it out loud.").font(.subheadline)
                } else {
                    AnswerField(placeholder: "German word", language: .de, text: $answer, onSubmit: check)
                        .padding(10)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            Button("Skip to the goal", action: next).font(.subheadline)
        }
    }

    private func check() {
        let right = sameWords(answer, word.form)
        right ? Haptics.success() : Haptics.warning()
        isRight = right
    }

    private func advance() {
        guard !isLast else { return next() }
        index += 1
        answer = ""
        isRight = nil
    }
}

private struct TalkCallView: View {
    let call: VoiceCall
    let plan: TalkPlan?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(call.state == .connecting ? "Connecting…" : Duration.seconds(call.secondsLeft).formatted(.time(pattern: .minuteSecond)))
                    .font(.title.monospacedDigit().bold())
                    .accessibilityLabel(call.state == .connecting ? "Connecting" : "\(call.secondsLeft / 60) minutes left")
                if let plan {
                    // Only the meanings: the learner has to recall the German words.
                    Text("Use: " + plan.words.map(\.translation).joined(separator: " · "))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LanguageCode.de.accentColor)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(16)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(call.lines) { line in
                            Text(line.text)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .foregroundStyle(line.isLearner ? Color.white : Color.primary)
                                .background(
                                    line.isLearner ? LanguageCode.de.accentColor : Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                                .frame(maxWidth: .infinity, alignment: line.isLearner ? .trailing : .leading)
                                .accessibilityLabel((line.isLearner ? "You: " : "Tutor: ") + line.text)
                                .id(line.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: call.lines.last?.id) { _, last in
                    if let last { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }

            HStack(spacing: 16) {
                Button {
                    call.isMuted.toggle()
                } label: {
                    Label(call.isMuted ? "Unmute" : "Mute", systemImage: call.isMuted ? "mic.slash.fill" : "mic.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    call.end()
                } label: {
                    Label("End call", systemImage: "phone.down.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .font(.headline)
            .padding(16)
            .background(.bar)
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

private struct TalkResultView: View {
    @Environment(AppStore.self) private var store
    let result: TalkResult
    let done: () -> Void
    @State private var showTutor = false
    @State private var requested: Set<TalkNewWord> = []

    private var aloneCount: Int { result.words.filter { $0.status == "alone" }.count }

    var body: some View {
        TalkStep(
            title: "\(aloneCount) of \(result.words.count) words without help",
            subtitle: result.wentWell,
            button: "Done",
            action: done
        ) {
            TalkSection("Words") {
                ForEach(result.words) { word in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(word.form).font(.body.weight(.semibold))
                            Spacer()
                            Text(label(for: word.status))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(word.status == "alone" ? .green : .secondary)
                        }
                        if !word.sentence.isEmpty {
                            Text(word.sentence).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !result.corrections.isEmpty {
                Text("Fix your sentences").font(.headline)
                ForEach(result.corrections, id: \.self) { RepairCard(correction: $0) }
            }
            if !result.newWords.isEmpty {
                TalkSection("Words you were missing") {
                    ForEach(result.newWords, id: \.self) { word in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(word.text).font(.body.weight(.semibold))
                                Text(word.reason).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(requested.contains(word) ? "Show" : "Make a card") { makeCard(word) }
                                .buttonStyle(.bordered)
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            TalkSection("Next time") {
                Text(result.nextMission)
                Text(result.nextFocus).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showTutor) {
            NavigationStack {
                TutorView(overrideLanguage: .de, embeddedInSheet: true)
                    .navigationTitle("New card")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showTutor = false }
                        }
                    }
            }
        }
    }

    private func label(for status: String) -> String {
        switch status {
        case "alone": return "Without help"
        case "helped": return "With help"
        default: return "Not used"
        }
    }

    /// The tutor writes and checks the card; nothing is saved until the learner taps Add.
    private func makeCard(_ word: TalkNewWord) {
        if !requested.contains(word), !store.tutorReplyingLanguages.contains(.de) {
            requested.insert(word)
            store.sendTutorMessage("Propose a card for “\(word.text)”. I needed it in a conversation: \(word.reason)", in: .de)
        }
        showTutor = true
    }
}
