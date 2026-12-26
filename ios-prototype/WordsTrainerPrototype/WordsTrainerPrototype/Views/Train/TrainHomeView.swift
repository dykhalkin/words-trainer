import SwiftUI

struct TrainHomeView: View {
    @Environment(AppStore.self) private var store

    @Binding var showReminders: Bool
    @Binding var showReports: Bool
    @Binding var showHowItWorks: Bool
    @Binding var showSimulator: Bool

    @State private var showDeckPicker = false
    @State private var showContrastPicker = false
    @State private var showServerSync = false
    @State private var showTalk = false
    @AppStorage("quizInvitationHidden") private var quizInvitationHidden = false

    private var lang: LanguageCode { store.activeLanguage }
    private var dueCount: Int { store.dueCount(for: lang, deckId: store.selectedDeckId) }
    private var newCount: Int { store.newCount(for: lang, deckId: store.selectedDeckId) }
    private var totalActive: Int { store.cards(for: lang, deckId: store.selectedDeckId).count }
    private var otherLanguages: [LanguageCode] { LanguageCode.allCases.filter { $0 != lang } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    syncStatusBanner
                    quizInvitation
                    otherLanguagesStrip
                    deckScopeBar
                    heroPracticeCard
                    talkCard
                    levelAwareModesSection
                    decksPreviewSection
                    guidanceRow
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .refreshable {
                await store.syncWithServer()
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    activeLanguageMenu
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showReminders = true
                    } label: {
                        Image(systemName: store.quizSettings.isOn ? "bell.badge" : "bell.slash")
                    }
                    .accessibilityLabel("Lock Screen quiz")

                    Button {
                        showReports = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "flag")
                            if !store.reports.isEmpty {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 3, y: -2)
                            }
                        }
                    }
                    .accessibilityLabel("Open reports")

                    Button {
                        showSimulator = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(simulatorIsModified ? Color.orange : Color.accentColor)
                    }
                    .accessibilityLabel("Prototype state simulator")
                }
            }
            .sheet(isPresented: $showDeckPicker) {
                DeckPickerSheet()
            }
            .sheet(isPresented: $showContrastPicker) {
                ContrastPairPickerSheet()
            }
            .sheet(isPresented: $showServerSync) {
                ServerSyncSheet()
            }
            .fullScreenCover(isPresented: $showTalk) {
                TalkView(config: store.connectionConfig)
            }
        }
    }

    private var syncStatusBanner: some View {
        Button {
            showServerSync = true
        } label: {
            HStack(spacing: 8) {
                if !store.connectionConfig.useServerBackend {
                    Image(systemName: "externaldrive.badge.wifi")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(lang.accentColor)
                    Text("Demo data · Tap to connect your account")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if store.isSyncing {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Syncing with server…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                } else if store.lastSyncError != nil || !store.outbox.isEmpty {
                    Image(systemName: "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(store.outbox.isEmpty
                         ? "Offline · using cached decks"
                         : "Offline · \(store.outbox.totalCount) queued to sync")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                } else {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("Server synced" + (store.learnerName.map { " · \($0)" } ?? ""))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var quizInvitation: some View {
        if store.connectionConfig.useServerBackend && !store.quizSettings.isOn && !quizInvitationHidden {
            HStack(spacing: 10) {
                Button { showReminders = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.iphone").foregroundStyle(lang.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Learn from your Lock Screen").font(.subheadline.weight(.semibold))
                            Text("A few quick questions a day").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                Button("Hide", systemImage: "xmark") { quizInvitationHidden = true }
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        }
    }

    private var simulatorIsModified: Bool {
        store.simConfig.aiUnavailable ||
        store.simConfig.forceGraderDisagreement ||
        store.simConfig.forceNothingDue ||
        store.simConfig.fastQuickTimer
    }

    // MARK: - Language Switcher & Cross-Language Due Strip

    private var activeLanguageMenu: some View {
        Menu {
            ForEach(LanguageCode.allCases) { option in
                Button {
                    store.switchLanguage(to: option)
                } label: {
                    let due = store.dueCount(for: option)
                    let suffix = due > 0 ? "(\(due) due)" : "(caught up)"
                    Label("\(option.flag) \(option.displayName) · \(option.cefrLevel.rawValue) \(suffix)", systemImage: option == lang ? "checkmark" : "")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(lang.flag)
                    .font(.headline)
                Text(lang.displayName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(lang.cefrLevel.rawValue)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(lang.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(lang.accentColor.opacity(0.14))
                    .clipShape(Capsule())
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(Capsule())
        }
    }

    private var otherLanguagesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(otherLanguages) { other in
                    let otherDue = store.dueCount(for: other)
                    let otherNew = store.newCount(for: other)
                    Button {
                        store.switchLanguage(to: other)
                    } label: {
                        HStack(spacing: 6) {
                            Text(other.flag)
                                .font(.subheadline)
                            Text("\(other.shortCode) · \(other.cefrLevel.rawValue)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            if otherDue > 0 {
                                Text("\(otherDue) due")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(other.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(other.accentColor.opacity(0.12))
                                    .clipShape(Capsule())
                            } else if otherNew > 0 {
                                Text("\(otherNew) new")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Done")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Deck Scope Pill

    private var deckScopeBar: some View {
        HStack {
            Button {
                showDeckPicker = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(lang.accentColor)
                    Text(store.activeDeckName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(lang.cefrLevel.summaryLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Hero Practice Card

    /// Voice lessons are written for German only so far.
    @ViewBuilder
    private var talkCard: some View {
        if store.talkAvailable && lang == .de {
            Button { showTalk = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.title2)
                        .foregroundStyle(lang.accentColor)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Talk").font(.headline)
                        Text("Speak with the tutor about one clear goal")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .surfaceCard()
            }
            .buttonStyle(.plain)
        }
    }

    private var heroPracticeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Today's Session")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    if dueCount > 0 || newCount > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(dueCount)")
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)
                            Text("due")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.secondary)
                            if newCount > 0 {
                                Text("· \(newCount) new")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(lang.accentColor)
                            }
                        }
                    } else {
                        Text("All caught up")
                            .font(.title2.weight(.bold))
                        Text("Nothing more to review right now in \(store.activeDeckName).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                LanguageBadge(language: lang, showLevel: true)
            }

            // Stage distribution mini-bar
            stageMiniBar

            // Primary CTA
            Button {
                store.startPractice()
            } label: {
                HStack {
                    Image(systemName: "play.fill")
                    Text(dueCount > 0 || newCount > 0 ? "Start Practice" : "Check Queue")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(dueCount > 0 || newCount > 0 ? lang.accentColor : Color.secondary.opacity(0.25))
                .foregroundStyle(dueCount > 0 || newCount > 0 ? Color.white : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(lang.cefrLevel.isBeginner
                     ? "Focuses on recognition for new cards, then active recall."
                     : "Due cards first · every 4th exercise introduces a new card.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .surfaceCard(padding: 18)
    }

    private var stageMiniBar: some View {
        let dist = store.stageDistribution(for: lang, deckId: store.selectedDeckId)
        let total = max(1, dist.reduce(0) { $0 + $1.1 })
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(dist, id: \.0) { stage, count in
                        if count > 0 {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(stage.color)
                                .frame(width: max(6, geo.size.width * CGFloat(count) / CGFloat(total) - 2))
                        }
                    }
                }
            }
            .frame(height: 7)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(dist.filter { $0.1 > 0 }, id: \.0) { stage, count in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(stage.color)
                                .frame(width: 6, height: 6)
                            Text("\(stage.shortName) \(count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Level-Aware Training Modes

    private var levelAwareModesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(lang.cefrLevel.isBeginner ? "Recommended for A1" : "Practice Modes")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if store.simConfig.aiUnavailable {
                    Label("AI offline", systemImage: "wifi.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 4)

            if lang.cefrLevel.isBeginner {
                // Beginner layout: Quick 5m promoted as primary warm-up; Context & Contrast tucked below
                modeCardWide(
                    title: "Quick · 5 min",
                    subtitle: "Fast choice warm-up, alternating directions. Builds recognition rhythm.",
                    icon: "timer",
                    tint: lang.accentColor,
                    badge: "Great for A1"
                ) {
                    store.startQuickSession()
                }

                HStack(spacing: 10) {
                    modeCardCompact(
                        title: "Context",
                        subtitle: "Short survival replies · no stakes",
                        icon: "text.bubble",
                        tint: .indigo,
                        aiRequired: true
                    ) {
                        store.startContextPractice()
                    }
                    modeCardCompact(
                        title: "Contrast",
                        subtitle: "Compare 2 close words",
                        icon: "arrow.left.arrow.right",
                        tint: .teal,
                        aiRequired: true
                    ) {
                        showContrastPicker = true
                    }
                }
            } else {
                // Intermediate / Upper-Intermediate layout: Context & Contrast elevated alongside Quick
                HStack(spacing: 10) {
                    modeCardCompact(
                        title: "Quick · 5m",
                        subtitle: "Choice warm-up, alternating",
                        icon: "timer",
                        tint: lang.accentColor,
                        aiRequired: false
                    ) {
                        store.startQuickSession()
                    }
                    modeCardCompact(
                        title: "Context",
                        subtitle: "Free production · zero stakes",
                        icon: "text.bubble",
                        tint: .indigo,
                        aiRequired: true
                    ) {
                        store.startContextPractice()
                    }
                }

                modeCardWide(
                    title: "Contrast · 3 exercises",
                    subtitle: "Learn when to use each of two close expressions (e.g., \(contrastHintPair)).",
                    icon: "arrow.left.arrow.right",
                    tint: .teal,
                    badge: "No schedule impact"
                ) {
                    showContrastPicker = true
                }
            }
        }
    }

    private var contrastHintPair: String {
        switch lang {
        case .de: return "zugänglich / verfügbar"
        case .en: return "mitigate / reduce"
        case .es: return "entender / comprender"
        }
    }

    private func modeCardWide(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        badge: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.13))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .surfaceCard(padding: 14)
        }
        .buttonStyle(.plain)
    }

    private func modeCardCompact(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        aiRequired: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.headline)
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.13))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Spacer()
                    if aiRequired && store.simConfig.aiUnavailable {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(padding: 14)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Decks Preview

    private var decksPreviewSection: some View {
        let decks = store.activeDecks(for: lang)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(lang.displayName) Decks")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Button("All decks") {
                    showDeckPicker = true
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(decks.enumerated()), id: \.element.id) { index, deck in
                    let deckDue = store.dueCount(for: lang, deckId: deck.id)
                    let deckTotal = store.cards(for: lang, deckId: deck.id).count
                    let isSelected = store.selectedDeckId == deck.id

                    Button {
                        withAnimation(.snappy) {
                            store.selectedDeckId = isSelected ? nil : deck.id
                        }
                        Haptics.light()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(deck.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if isSelected {
                                        Text("Selected")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(lang.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(lang.accentColor.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(deck.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(deckDue) due")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(deckDue > 0 ? lang.accentColor : .secondary)
                                Text("\(deckTotal) cards")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < decks.count - 1 {
                        Divider().padding(.leading, 14)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var guidanceRow: some View {
        Button {
            showHowItWorks = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "book.pages")
                    .foregroundStyle(.secondary)
                Text("How learning & fair grading work")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .surfaceCard(padding: 14)
        }
        .buttonStyle(.plain)
    }
}
