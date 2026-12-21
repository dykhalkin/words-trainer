import SwiftUI
import Charts

struct ProgressDashboardView: View {
    @Environment(AppStore.self) private var store
    @State private var selectedDeckFilter: UUID? = nil

    private var lang: LanguageCode { store.activeLanguage }
    private var scopedCards: [Card] { store.cards(for: lang, deckId: selectedDeckFilter, activeOnly: true) }
    private var activityPoints: [DailyActivityPoint] { store.weeklyActivityByLanguage[lang] ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    crossLanguageSummaryStrip
                    deckFilterBar
                    kpiGrid
                    todayCard
                    weeklyActivityChartCard
                    stageBreakdownCard
                    if selectedDeckFilter == nil {
                        overallHealthCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .refreshable {
                await store.syncWithServer()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Progress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    LanguageBadge(language: lang, showLevel: true)
                }
            }
            .onChange(of: store.activeLanguage) { _, _ in
                selectedDeckFilter = nil
            }
        }
    }

    // MARK: - Cross-Language Quick Switch Strip

    private var crossLanguageSummaryStrip: some View {
        HStack(spacing: 10) {
            ForEach(LanguageCode.allCases) { option in
                let isSelected = option == lang
                let due = store.dueCount(for: option)
                let total = store.cards(for: option).count
                Button {
                    store.switchLanguage(to: option)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(option.flag)
                            Text(option.shortCode)
                                .font(.caption.weight(.bold))
                            Spacer()
                            Text(option.cefrLevel.rawValue)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(option.accentColor)
                        }
                        Text("\(due) due · \(total)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? option.accentColor.opacity(0.14) : Color(.secondarySystemGroupedBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? option.accentColor : Color.clear, lineWidth: 1.5)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var deckFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "All active decks", isSelected: selectedDeckFilter == nil) {
                    selectedDeckFilter = nil
                }
                ForEach(store.activeDecks(for: lang)) { deck in
                    filterChip(title: deck.name, isSelected: selectedDeckFilter == deck.id) {
                        selectedDeckFilter = deck.id
                    }
                }
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? lang.accentColor : Color(.secondarySystemGroupedBackground))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - KPI Grid

    private var kpiGrid: some View {
        let active = scopedCards.count
        let newCount = scopedCards.filter { $0.stage == .new }.count
        let started = active - newCount
        let due = store.dueCount(for: lang, deckId: selectedDeckFilter)

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            kpiTile(label: "Due now", value: "\(due)", tint: lang.accentColor)
            kpiTile(label: "Active cards", value: "\(active)", tint: .primary)
            kpiTile(label: "Started", value: "\(started)", tint: .blue)
            kpiTile(label: "New", value: "\(newCount)", tint: .secondary)
        }
    }

    private func kpiTile(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 14)
    }

    // MARK: - Today & 7-Day Activity

    private var activeServerStats: StatsSnapshotDTO? {
        guard store.connectionConfig.useServerBackend else { return nil }
        if let deckId = selectedDeckFilter {
            return store.serverStatsByDeck[deckId]
        }
        return store.serverStatsOverall
    }

    private var todayCard: some View {
        let today = activeServerStats.map { ($0.today.reviewAttempts, $0.today.uniqueWords) } ?? store.todayStats(for: lang)
        let total7d = activeServerStats?.reviewsLast7d.count ?? activityPoints.reduce(0) { $0 + $1.reviews }
        let accuracyLabel: String = {
            if let snap = activeServerStats {
                if let acc = snap.reviewsLast7d.accuracy {
                    return "\(Int((acc * 100).rounded()))% (\(total7d))"
                }
                return "— (0)"
            }
            let pct = lang == .es ? 86 : (lang == .de ? 82 : 89)
            return "\(pct)% (\(total7d))"
        }()

        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Today")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text("\(today.0) reviews · \(today.1) cards")
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("7d Accuracy")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(accuracyLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
        .surfaceCard(padding: 16)
    }

    private var weeklyActivityChartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Last 7 Days")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Schedule-affecting reviews")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Chart(activityPoints) { point in
                BarMark(
                    x: .value("Day", point.dayLabel),
                    y: .value("Reviews", point.reviews)
                )
                .foregroundStyle(lang.accentColor.gradient)
                .cornerRadius(5)
            }
            .frame(height: 150)
            .chartYAxis {
                AxisMarks(position: .leading)
            }
        }
        .surfaceCard(padding: 16)
    }

    // MARK: - Stage Breakdown

    private var stageBreakdownCard: some View {
        let dist = store.stageDistribution(for: lang, deckId: selectedDeckFilter)
        let maxCount = max(1, dist.map(\.1).max() ?? 1)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Cards by Stage")
                .font(.subheadline.weight(.semibold))

            ForEach(dist, id: \.0) { stage, count in
                HStack(spacing: 10) {
                    Text(stage.rawValue)
                        .font(.caption.weight(.medium))
                        .frame(width: 104, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color(.tertiarySystemGroupedBackground))
                            Capsule()
                                .fill(stage.color)
                                .frame(width: count == 0 ? 0 : max(8, geo.size.width * CGFloat(count) / CGFloat(maxCount)))
                        }
                    }
                    .frame(height: 8)

                    Text("\(count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private var overallHealthCard: some View {
        HStack {
            Label("Needs fix: \(store.needsFixCount(for: lang))", systemImage: "wrench.and.screwdriver")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Label("Archived: \(store.archivedCount(for: lang))", systemImage: "archivebox")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .surfaceCard(padding: 14)
    }
}
