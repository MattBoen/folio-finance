import SwiftUI

/// Money health: your usual month (income, usual spending) and the four health scores.
/// This month's spending and budget live on the Spending tab, so this page doesn't repeat them.
struct PlanView: View {
    var embedded = false
    /// Insights the opener already has, so the page arrives full instead of loading.
    var initial: Insights? = nil
    @EnvironmentObject private var auth: AuthManager
    @AppStorage("ageEntered") private var ageEntered = 0
    @State private var insights: Insights?
    @State private var loaded = false
    @State private var isLoading = false
    @State private var error: String?
    @State private var showIncome = false
    @State private var sheet: PlanSheetKind?
    @Namespace private var zoom

    var body: some View {
        Group {
            if embedded { core } else { NavigationStack { core } }
        }
        .onAppear { if insights == nil, let initial { insights = initial; loaded = true } }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .healthChanged)) { _ in Task { await load() } }
    }

    private var core: some View {
            ZStack {
                Wash(tone: .plan)
                ScrollView {
                    VStack(spacing: 14) {
                        if let error { ErrorBanner(message: error) { Task { await load() } } }
                        if insights == nil && !loaded && error == nil { LoadingSkeleton(rows: 3) }
                        if let insights {
                            if insights.dataQuality.transactionCount == 0 && insights.income.source == "none" {
                                EmptyStateCard(
                                    symbol: "hourglass",
                                    title: "This builds as you go",
                                    message: "Connect an account or add a few transactions and Folio will work out your income, your usual spending, and how you're doing."
                                )
                            }
                            healthCard(insights.health).flowIn(0)
                            incomeCard(insights).flowIn(1)
                            #if !PERSONAL
                            ScheduleLinkCard().flowIn(2)
                            #endif
                            Text("General information based on your own data, not financial advice.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .folioRefresh { await load() }
            }
            .titledUnlessEmbedded("Money health", embedded: embedded)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileMenu() } }
            .environment(\.zoomNamespace, zoom)
            .sheet(item: $sheet) { kind in
                if case .health = kind { sheetContent(kind).presentationDragIndicator(.visible) }
                else { sheetContent(kind).zoomed(from: kind.id, in: zoom) }
            }
            .sheet(isPresented: $showIncome) {
                IncomeView()
            }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ kind: PlanSheetKind) -> some View {
        if let insights {
            switch kind {
            case .income:
                IncomeView()
            case .spending:
                SpendingPatternBreakdown(insights: insights)
            case .health(let metric):
                // Emergency fund has its own editable screen: which accounts count and what it's measured against.
                // Emergency fund and savings rate have their own editable screens.
                if metric == .emergency { EmergencyFundView() }
                else if metric == .savings { SavingsRateView() }
                else if metric == .credit { CreditUseView() }
                else { HealthBreakdown(metric: metric, insights: insights, hasAge: ageEntered > 0) }
            }
        }
    }

    /// Closes the breakdown, then opens an edit sheet once it has gone.
    private func handOff(_ open: @escaping () -> Void) {
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open() }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            .allowsHitTesting(false)
    }

    // MARK: Income + outflow

    private func incomeCard(_ i: Insights) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                TileButton(zoom: PlanSheetKind.income.id) { sheet = .income } content: {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Usual monthly income").font(.subheadline).foregroundStyle(.secondary)
                            CountingText(i.income.monthly > 0 ? money(i.income.monthly) : "Not found yet")
                                .font(.system(size: 32, weight: .bold, design: .rounded)).monospacedDigit().sensitive()
                        }
                        Text(incomeCaption(i.income)).font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)

                        if !i.income.sources.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(i.income.sources) { s in
                                    HStack {
                                        Text(s.name).font(.subheadline).lineLimit(1)
                                        Text(s.frequency.capitalized).font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                        CountingText(money(s.monthly)).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 10) {
                        Button("Edit") { showIncome = true }.font(.subheadline.weight(.semibold))
                        chevron
                    }
                }

                if i.outflow.monthlyAverage > 0 {
                    Divider()
                    TileButton(zoom: PlanSheetKind.spending.id) { sheet = .spending } content: {
                        HStack(alignment: .top) {
                            stat("Usual spending", money(i.outflow.monthlyAverage), "per month")
                            stat("Bills & fixed", money(i.outflow.fixed), "recurring")
                            stat("Flexible", money(i.outflow.variable), "day to day")
                            chevron.padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
            }
        }
    }

    private func incomeCaption(_ inc: Insights.Income) -> String {
        switch inc.source {
        case "manual": return "Set by you. Tap Edit to go back to detected income."
        case "detected": return "Found from your deposits · \(inc.confidence) confidence"
        default: return "We'll look for regular deposits once there's some activity. You can also enter it yourself."
        }
    }

    private func stat(_ label: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            CountingText(value).font(.headline).monospacedDigit().sensitive()
            Text(sub).font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Health

    private func healthCard(_ h: Insights.Health) -> some View {
        VStack(spacing: 8) {
            SectionTitle("How you're doing")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                healthTile(.savings, h.savingsRate.map { "\(Int(($0 * 100).rounded()))%" }, "of income kept", status: h.savingsRate.map { $0 >= 0.15 ? .good : $0 >= 0.05 ? .ok : .attention }, hint: "Many people aim for 15% or more")
                healthTile(.emergency, h.emergencyFundMonths.map { String(format: "%.1f mo", $0) }, "covered by your fund", status: h.emergencyFundMonths.map { $0 >= 3 ? .good : $0 >= 1 ? .ok : .attention }, hint: "3 to 6 months is a common goal")
                healthTile(.credit, h.creditUtilization.map { "\(Int(($0 * 100).rounded()))%" }, "of card limits", status: h.creditUtilization.map { $0 <= 0.10 ? .good : $0 <= 0.30 ? .ok : .attention }, hint: "Under 30% helps your credit score")
                healthTile(.debt, h.debtPaymentRatio.map { "\(Int(($0 * 100).rounded()))%" }, "of income", status: h.debtPaymentRatio.map { $0 <= 0.20 ? .good : $0 <= 0.36 ? .ok : .attention }, hint: "Lenders like to see under 36%")
            }
        }
    }

    private enum Status { case good, ok, attention
        var color: Color { switch self { case .good: .green; case .ok: .orange; case .attention: .red } }
        var label: String { switch self { case .good: "Strong"; case .ok: "Okay"; case .attention: "Needs care" } }
    }

    private func healthTile(_ metric: HealthMetric, _ value: String?, _ sub: String, status: Status?, hint: String) -> some View {
        TileButton(gentle: true) { sheet = .health(metric) } content: {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(status?.color ?? .gray).frame(width: 8, height: 8)
                        Text(metric.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        chevron
                    }
                    Text(value ?? "—").font(.title2.bold()).monospacedDigit().sensitive()
                    Text(value == nil ? "Not enough data yet" : sub).font(.caption).foregroundStyle(.secondary)
                    Text(hint).font(.caption2).foregroundStyle(.tertiary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
        }
    }


    // MARK: Data

    private func load() async {
        isLoading = true
        error = nil
        do {
            let i: Insights = try await auth.withFreshToken(.insights)
            withAnimation(.smooth) { insights = i }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
        loaded = true
    }
}

struct ProgressBar: View {
    var fraction: Double
    var color: Color
    /// A lighter fill ahead of the solid one (where a pace would end up).
    var projected: Double? = nil
    /// A thin tick, for a line the bar is measured against (the end of a budget).
    var marker: Double? = nil
    @State private var grown = false
    @State private var leftAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let f = grown ? min(max(fraction, 0), 1) : 0
        GeometryReader { geo in
            Capsule().fill(color.opacity(0.18))
                .overlay(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        if let projected { Capsule().fill(color.opacity(0.38)).frame(width: max(6, geo.size.width * (grown ? min(max(projected, 0), 1) : 0))) }
                        Capsule().fill(color).frame(width: max(6, geo.size.width * f))
                    }
                }
                .overlay(alignment: .leading) {
                    if let marker { Capsule().fill(Color.primary.opacity(0.6)).frame(width: 2, height: 11).offset(x: geo.size.width * min(max(marker, 0), 1) - 1) }
                }
        }
        .frame(height: 7)
        .animation(Motion.spring, value: fraction)
        .onAppear {
            // Bars fill in from empty the first time, and again when you come back after a while.
            if reduceMotion { grown = true; return }
            let fill: @MainActor () -> Void = { withAnimation(Motion.reveal.delay(0.12)) { grown = true } }
            if Replay.due(leftAt) { Replay.restart(reset: { grown = false }, run: fill) }
            else if leftAt == nil || !grown { fill() }
        }
        .onDisappear { leftAt = Date() }
    }
}

// MARK: - Edit sheets

struct IncomeSheet: View {
    let current: Double
    let isManual: Bool
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthManager
    @State private var text = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField("0", text: $text).keyboardType(.decimalPad)
                    }
                } header: { Text("Monthly income after taxes") } footer: {
                    Text("Folio uses this for your savings rate and budget. Leave it to use what we detect from your deposits.")
                }
                if isManual {
                    Section { Button("Use detected income") { Task { await save(nil) } } }
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle("Income")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save(Double(text.replacingOccurrences(of: ",", with: ""))) } } label: {
                        if saving { ProgressView() } else { Text("Save").bold() }
                    }
                    .disabled(Double(text.replacingOccurrences(of: ",", with: "")) == nil || saving)
                }
            }
            .onAppear { if current > 0 { text = String(Int(current.rounded())) } }
        }
        .presentationDetents([.medium])
    }

    private func save(_ value: Double?) async {
        saving = true
        do {
            let _: AnyDecodable = try await auth.withFreshToken(.setIncome(monthly: value))
            onSaved(); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }
}

struct AgeSheet: View {
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthManager
    @State private var age = 35
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Age: \(age)", value: $age, in: 18...90)
                } footer: { Text("Used only to tailor general investing ideas, like how much of a portfolio people your age often hold in stocks.") }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle("Your age")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }.disabled(saving)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        saving = true
        let year = Calendar.current.component(.year, from: Date()) - age
        do {
            let _: AnyDecodable = try await auth.withFreshToken(.setBirthYear(year))
            UserDefaults.standard.set(age, forKey: "ageEntered")
            onSaved(); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }
}

struct EditBudgetSheet: View {
    struct Row: Identifiable { let id = UUID(); var category: String; var amount: String }

    let suggestions: [Insights.BudgetItem]
    /// What you've really spent per month in each category lately, and how many months that covers.
    let averages: [String: Double]
    let months: Double?
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthManager
    @State private var rows: [Row]
    @State private var saving = false
    @State private var error: String?

    init(lines: [BudgetLine], suggestions: [Insights.BudgetItem], outflow: Insights.Outflow? = nil, onSaved: @escaping () -> Void) {
        self.suggestions = suggestions
        let recent = outflow?.recentByCategory.flatMap { $0.isEmpty ? nil : $0 }
        self.averages = Dictionary((recent ?? outflow?.byCategory ?? []).map { ($0.category, $0.monthlyAverage) }, uniquingKeysWith: +)
        self.months = recent == nil ? outflow?.window?.months : outflow?.recentMonths
        self.onSaved = onSaved
        _rows = State(initialValue: lines.map { Row(category: $0.category, amount: String(Int($0.monthlyAmount.rounded()))) })
    }

    private var available: [String] {
        Categories.choices.filter { c in c != "Income" && !rows.contains { $0.category == c } }
    }
    private var total: Double { rows.reduce(0) { $0 + (Double($1.amount) ?? 0) } }
    @State private var redone = false

    /// "the last 3 months", for saying where the averages come from.
    private var span: String {
        guard let months else { return "your recent history" }
        let n = Int(months.rounded())
        return n <= 1 ? "the last month" : "the last \(n) months"
    }

    private var footnote: String {
        var t = "Total \(money(total)) a month."
        let usual = averages.values.reduce(0, +)
        if usual > 0 { t += " You've been spending about \(money(usual)), averaged over \(span)." }
        return t + " Swipe to remove a category."
    }

    /// Swaps in Folio's draft from your recent spending. Only saved if you tap Save.
    private func redo() {
        withAnimation(Motion.spring) {
            rows = suggestions.map { Row(category: $0.category, amount: String(Int($0.amount.rounded()))) }
            redone = true
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($rows) { $row in
                        HStack(spacing: 12) {
                            IconBadge(symbol: Categories.style(row.category).symbol, color: Categories.style(row.category).color, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.category)
                                if !averages.isEmpty {
                                    Text(averages[row.category].map { "Avg \(money($0)) a month" } ?? "No recent spending")
                                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().sensitive()
                                }
                            }
                            Spacer()
                            Text("$").foregroundStyle(.secondary)
                            TextField("0", text: $row.amount).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80)
                        }
                    }
                    .onDelete { rows.remove(atOffsets: $0) }
                } header: { Text("Monthly targets") } footer: { CountingText(footnote) }

                if !available.isEmpty {
                    Section {
                        Menu {
                            ForEach(available, id: \.self) { c in
                                Button(averages[c].map { "\(c) · avg \(money($0))" } ?? c) {
                                    let hint = suggestions.first { $0.category == c }?.amount
                                    rows.append(Row(category: c, amount: hint.map { String(Int($0.rounded())) } ?? ""))
                                }
                            }
                        } label: { Label("Add a category", systemImage: "plus.circle.fill") }
                    }
                }
                if !suggestions.isEmpty {
                    Section {
                        Button { redo() } label: {
                            Label(redone ? "Folio redid it" : "Have Folio redo it", systemImage: redone ? "checkmark.circle.fill" : "arrow.clockwise")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .disabled(redone)
                    } footer: {
                        Text(redone
                             ? "Folio's draft is filled in above. Change anything you like, then tap Save. Cancel keeps your old budget."
                             : "Folio rebuilds every target from what you've actually spent over the last few months. Nothing changes until you tap Save.")
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }.disabled(saving)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        saving = true
        do {
            let items = rows.compactMap { r -> (category: String, amount: Double)? in
                guard let a = Double(r.amount), a > 0 else { return nil }
                return (r.category, a)
            }
            let _: BudgetsResponse = try await auth.withFreshToken(.saveBudget(items))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved(); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }
}
