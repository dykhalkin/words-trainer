import SwiftUI

@main
struct WordsTrainerPrototypeApp: App {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active && store.connectionConfig.isConfigured {
                        Task {
                            await store.syncWithServer()
                        }
                    }
                }
        }
    }
}
