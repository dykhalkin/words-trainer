import SwiftUI

@main
struct WordsTrainerPrototypeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var store: AppStore { delegate.store }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .onOpenURL { store.openQuiz(url: $0) }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active { store.refreshQuiz() }
                    if newPhase == .active && store.connectionConfig.isConfigured {
                        Task {
                            await store.syncWithServer()
                        }
                    }
                }
        }
    }
}
