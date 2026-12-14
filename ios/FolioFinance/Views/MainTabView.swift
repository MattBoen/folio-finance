import SwiftUI

struct MainTabView: View {
    @StateObject private var router = TabRouter()

    var body: some View {
        TabView(selection: $router.selected) {
            OverviewView()
                .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }
                .tag(AppTab.overview)

            SpendingHostView()
                .tabItem { Label("Spending", systemImage: "chart.pie.fill") }
                .tag(AppTab.spending)

            InvestingView()
                .tabItem { Label("Investing", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(AppTab.investing)

            MoneyView()
                .tabItem { Label("Money", systemImage: "creditcard.fill") }
                .tag(AppTab.money)

            AskView()
                .tabItem { Label("Ask Folio", systemImage: "text.bubble.fill") }
                .tag(AppTab.ask)
        }
        .environmentObject(router)
        .sensoryFeedback(.selection, trigger: router.selected)
    }
}

/// Shows setup the first time a signed-in user has no accounts.
struct RootView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var billing: BillingManager
    @State private var showSetup = false
    #if DEBUG
    @State private var debugBills = ProcessInfo.processInfo.arguments.contains("-showBills")
    #endif

    var body: some View {
        MainTabView()
            .confirmsPendingBank(active: !showSetup)
            .modifier(BillReminderUpkeep())
            #if DEBUG
            .fullScreenCover(isPresented: $debugBills) { NavigationStack { BillsView() }.environmentObject(auth) }
            #endif
            .fullScreenCover(isPresented: Binding(get: { billing.locked && !showSetup }, set: { _ in })) {
                PaywallGate()
            }
            .fullScreenCover(isPresented: $showSetup) {
                OnboardingFlow {
                    auth.markSetupSeen()
                    showSetup = false
                }
            }
            .task {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-showOnboarding") { showSetup = true; return }
                #endif
                guard !auth.isDemo else { return }
                if !auth.hasSeenSetup {
                    showSetup = true
                    return
                }
            }
    }

}
