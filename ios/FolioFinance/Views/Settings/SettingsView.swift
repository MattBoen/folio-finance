import SwiftUI

/// Account info and every preference in one place, opened from the profile menu.
struct SettingsView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var router: TabRouter
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hideAmounts") private var hide = false
    @EnvironmentObject private var billing: BillingManager
    @Environment(\.openURL) private var openURL
    @ObservedObject private var ask = AskState.shared
    @State private var billingError: String?
    @State private var showPaywall = false

    @State private var accountCount = 0
    @State private var banks: [PlaidItem] = []
    @State private var confirmSignOut = false
    @State private var showSetup = false
    @State private var showDelete = false
    @State private var deletePassword = ""
    @State private var deleteError: String?
    @State private var exporting = false
    @State private var exportFile: ExportFile?
    @State private var exportError: String?

    private var initial: String {
        String((auth.currentEmail ?? "F").first ?? "F").uppercased()
    }

    private var lastSync: Date? { banks.compactMap(\.lastSyncedAt).max() }

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Text(initial)
                            .font(.title2.bold()).foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(LinearGradient(colors: [Color.heroTop, Color.accentColor], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(auth.isDemo ? "Sample data" : (auth.currentEmail ?? "Your account")).font(.headline).lineLimit(1)
                            Text(auth.isDemo ? "Changes aren't saved in demo mode" : "Signed in").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    infoRow("Accounts", "\(accountCount)", symbol: "creditcard")
                    infoRow("Connected banks", "\(banks.count)", symbol: "building.columns")
                    if let lastSync {
                        infoRow("Last bank sync", lastSync.formatted(.relative(presentation: .named)), symbol: "arrow.triangle.2.circlepath")
                    }
                }

                if let b = billing.status, !auth.isDemo, b.configured || b.entitled {
                    Section {
                        infoRow("Plan", planText(b), symbol: "creditcard.and.123")
                        if let end = b.currentPeriodEnd, b.status != "none" {
                            infoRow(b.cancelAtPeriodEnd ? "Ends" : "Renews", end.formatted(date: .abbreviated, time: .omitted), symbol: "calendar")
                        }
                        Button {
                            if b.status == "none" || b.status == "canceled" { showPaywall = true } else { Task { await manageBilling() } }
                        } label: {
                            Label(b.status == "none" || b.status == "canceled" ? "Choose a plan" : "Manage subscription", systemImage: "arrow.up.right.square")
                        }
                        if let billingError { Text(billingError).font(.footnote).foregroundStyle(.red) }
                    } header: { Text("Subscription") } footer: {
                        Text("Payments are handled securely by Stripe in your browser. Cancel any time.")
                    }
                }

                Section("Banks and accounts") {
                    Button {
                        UserDefaults.standard.set(MoneyView.Segment.accounts.rawValue, forKey: "moneySegment")
                        router.selected = .money
                        dismiss()
                    } label: { Label("Manage accounts and banks", systemImage: "link") }
                    if !auth.isDemo {
                        Button { showSetup = true } label: { Label("Run setup again", systemImage: "arrow.counterclockwise") }
                    }
                }

                Section {
                    BillReminderControls()
                } header: { Text("Reminders") } footer: {
                    Text("Your iPhone reminds you at 9 AM before bills and subscriptions are due. Bill names can show on your lock screen; amounts are left out when Hide amounts is on.")
                }

                Section {
                    Toggle(isOn: $hide) { Label("Hide amounts", systemImage: "eye.slash") }
                    AppearancePicker()
                    Toggle(isOn: Binding(get: { ask.enabled }, set: { on in Task { _ = await ask.set(on, auth: auth) } })) {
                        Label("Ask Folio", systemImage: "text.bubble")
                    }
                } header: { Text("Preferences") } footer: {
                    Text("Ask Folio sends your questions and the figures it needs to answer them to Anthropic, the company that makes the Claude AI. Turn it off any time.")
                }

                if !auth.isDemo {
                    Section {
                        Button { Task { await export() } } label: {
                            HStack {
                                Label(exporting ? "Preparing your file…" : "Download my data", systemImage: "square.and.arrow.down")
                                Spacer()
                                if exporting { ProgressView() }
                            }
                        }
                        .disabled(exporting)
                        if let exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                    } header: { Text("Your data") } footer: {
                        Text("A copy of your accounts, transactions, budgets and settings. Usually takes a few seconds.")
                    }
                }

                Section("About") {
                    Link(destination: AppLinks.help) { Label("Help", systemImage: "questionmark.circle") }
                    Link(destination: AppLinks.privacy) { Label("Privacy Policy", systemImage: "hand.raised") }
                    Link(destination: AppLinks.terms) { Label("Terms of Use", systemImage: "doc.text") }
                    Link(destination: AppLinks.support) { Label("Contact Support", systemImage: "envelope") }
                    infoRow("Version", version, symbol: "info.circle")
                }

                Section {
                    Button(role: .destructive) { confirmSignOut = true } label: {
                        Label(auth.isDemo ? "Exit demo" : "Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    if !auth.isDemo {
                        Button(role: .destructive) { deleteError = nil; deletePassword = ""; showDelete = true } label: {
                            Label("Delete Account", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(isPresented: $showSetup) { OnboardingFlow { showSetup = false } }
            .sheet(isPresented: $showPaywall) {
                ZStack { Wash(tone: .balance); PaywallContent(onSkip: { showPaywall = false }) }
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: billing.status?.entitled) { _, ok in if ok == true { showPaywall = false } }
            .alert("Delete your account?", isPresented: $showDelete) {
                SecureField("Password", text: $deletePassword)
                Button("Delete Everything", role: .destructive) {
                    Task { if let message = await auth.deleteAccount(password: deletePassword) { deleteError = message } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your accounts, transactions, budgets and settings, disconnects your banks and cancels any subscription. It can't be undone. Enter your password to confirm.")
            }
            .alert("Couldn't delete account", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(deleteError ?? "") }
            .confirmationDialog(auth.isDemo ? "Exit the demo?" : "Sign out of Folio?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button(auth.isDemo ? "Exit demo" : "Sign out", role: .destructive) { auth.logout() }
            }
            .sheet(item: $exportFile, onDismiss: removeExport) { file in ShareSheet(items: [file.url]) }
            .task { await load(); await billing.refresh(auth) }
        }
        .presentationDetents([.large])
    }

    private func infoRow(_ title: String, _ value: String, symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func planText(_ b: BillingStatus) -> String {
        switch b.status {
        case "trialing": return "Free trial"
        case "active": return b.interval == "year" ? "Yearly" : b.interval == "month" ? "Monthly" : "Active"
        case "past_due": return "Payment due"
        case "canceled": return "Cancelled"
        default: return b.entitled ? "Included" : "Not subscribed"
        }
    }

    private func export() async {
        exporting = true; exportError = nil
        do {
            let data = try await auth.exportData()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Folio-data-\(dayString(Date())).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportFile = ExportFile(url: url)
        } catch { exportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        exporting = false
    }

    /// The copy on the phone is only needed while the share sheet is open.
    private func removeExport() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Folio-data-\(dayString(Date())).json"))
    }

    private func manageBilling() async {
        billingError = nil
        do {
            openURL(try await billing.portalURL(auth: auth))
        } catch { billingError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func load() async {
        if let r: AccountsResponse = try? await auth.withFreshToken(.accounts) { accountCount = r.accounts.count }
        if !auth.isDemo, let r: PlaidItemsResponse = try? await auth.withFreshToken(.plaidItems) { banks = r.items }
    }
}

private struct ExportFile: Identifiable { let url: URL; var id: URL { url } }

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Profile menu (Folio's own; Folio Desktop has its own too, because Settings differs)

struct ProfileMenu: View {
    @EnvironmentObject private var auth: AuthManager
    @AppStorage("hideAmounts") private var hide = false
    @State private var showSettings = false

    var body: some View {
        Menu {
            Section(auth.isDemo ? "Sample data" : (auth.currentEmail ?? "Your account")) {
                if auth.isDemo { Text("Changes aren't saved in demo mode") }
            }
            Button { showSettings = true } label: { Label("Settings and account", systemImage: "gearshape") }
            Toggle(isOn: $hide) { Label("Hide amounts", systemImage: "eye.slash") }
        } label: {
            Image(systemName: "person.crop.circle")
                .accessibilityLabel("Account and settings")
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
    }
}
