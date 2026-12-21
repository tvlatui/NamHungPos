import SwiftUI

@main
struct NamHungPOSApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var theme = ThemeManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                .environmentObject(theme)
                .preferredColorScheme(theme.themeId.colorScheme)
                .tint(theme.themeId.accent)
                .task {
                    await store.syncAll(force: false)
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        Task {
                            if !store.isConnected || !store.pendingOfflineInvoices.isEmpty {
                                await store.reconnectAndSyncAll(silent: true)
                            }
                        }
                    }
                }
        }
    }
}
