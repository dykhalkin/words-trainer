import SwiftUI

struct RootTabView: View {
    @Environment(AppStore.self) private var store

    @State private var selectedTab: Int = 0
    @State private var showReminders = false
    @State private var showReports = false
    @State private var showHowItWorks = false
    @State private var showSimulator = false

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                TrainHomeView(
                    showReminders: $showReminders,
                    showReports: $showReports,
                    showHowItWorks: $showHowItWorks,
                    showSimulator: $showSimulator
                )
                .tabItem {
                    Label("Train", systemImage: "bolt.fill")
                }
                .tag(0)

                TutorView()
                    .tabItem {
                        Label("Tutor", systemImage: "bubble.left.and.bubble.right.fill")
                    }
                    .tag(1)

                ProgressDashboardView()
                    .tabItem {
                        Label("Progress", systemImage: "chart.bar.fill")
                    }
                    .tag(2)
            }
            .tint(store.activeLanguage.accentColor)
            .fullScreenCover(isPresented: Binding(
                get: { store.activeSession != nil },
                set: { if !$0 { store.stopCurrentSession() } }
            )) {
                SessionContainerView()
            }
            .sheet(item: Binding(
                get: { store.latestSummary },
                set: { store.latestSummary = $0 }
            )) { summary in
                SessionSummaryView(summary: summary)
            }
            .sheet(item: Binding(
                get: { store.quizQuestion },
                set: { store.quizQuestion = $0 }
            )) { question in
                QuizSheet(question: question).id(question.id)
            }
            .sheet(isPresented: $showReminders) {
                RemindersSettingsView()
            }
            .sheet(isPresented: $showReports) {
                OpenReportsView()
            }
            .sheet(isPresented: $showHowItWorks) {
                HowItWorksView()
            }
            .sheet(isPresented: $showSimulator) {
                StateSimulatorSheet()
            }

            // Simulated incoming iOS Reminder push notification banner
            if store.showReminderPushBanner {
                reminderNotificationBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }

            // Subtle toast feedback
            if let toast = store.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.84))
                        .clipShape(Capsule())
                        .padding(.bottom, 64)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(15)
            }
        }
    }

    private var reminderNotificationBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill")
                    .font(.title3)
                    .foregroundStyle(store.activeLanguage.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("AiLang")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Text("now")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("\(store.activeLanguage.flag) 5 due \(store.activeLanguage.displayName) words waiting — quick 3-minute recall?")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    store.startReminderReview(language: store.activeLanguage)
                } label: {
                    Text("Review 5 words")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(store.activeLanguage.accentColor)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.snappy) {
                        store.showReminderPushBanner = false
                    }
                } label: {
                    Text("Dismiss")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .foregroundStyle(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}
