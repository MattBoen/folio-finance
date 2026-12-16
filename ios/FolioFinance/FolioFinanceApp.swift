import SwiftUI

@main
struct FolioFinanceApp: App {
    @StateObject private var authManager = AuthManager()
    @StateObject private var billing = BillingManager()
    @Environment(\.scenePhase) private var scenePhase

    init() { BillReminders.shared.start() }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    if authManager.isAuthenticated {
                        RootView().transition(.opacity)
                    } else {
                        LoginView().transition(.opacity)
                    }
                }
                .animation(.smooth, value: authManager.isAuthenticated)

                // Hides balances in the app switcher.
                if scenePhase != .active && authManager.isAuthenticated { PrivacyCover() }
            }
            .environmentObject(authManager)
            .environmentObject(billing)
            .appAppearance()
            .onChange(of: scenePhase) { _, phase in
                // Coming back from the browser after paying: pick up the new subscription.
                if phase == .active {
                    Task { await billing.refresh(authManager) }
                    if authManager.isAuthenticated { NotificationCenter.default.post(name: .accountsChanged, object: nil) } // coming back: screens reload right away
                }
            }
            // While the app is open, Overview, Accounts and Investing quietly reload every minute so the numbers keep up.
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    if authManager.isAuthenticated { NotificationCenter.default.post(name: .accountsChanged, object: nil) }
                }
            }
            .onChange(of: authManager.isAuthenticated) { Task { await billing.refresh(authManager) } }
            .task {
                await billing.refresh(authManager)
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-showOnboarding") || ProcessInfo.processInfo.arguments.contains("-showBills") { authManager.startDemo() }
                #endif
                await APIClient.shared.warmUp()
            }
        }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Wash(tone: .balance)
            BrandMark(size: 84)
        }
    }
}
