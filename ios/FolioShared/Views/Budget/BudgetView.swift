import SwiftUI
import Charts

/// One page for a month of money going out: what you spent, your budget for it, and every category with its target.
/// The budget lives here (not on a separate screen) so each category shows up once, with its spending and its limit together.
struct SpendingView: View {
    var embedded = false
    /// False while a host keeps this screen alive but hidden, so its toolbar button steps aside.
    var active = true
    /// This month's transactions when the opener already has them, so the page arrives full instead of loading.
    var initial: [Transaction]? = nil
    @EnvironmentObject private var auth: AuthManager
    @State private var donutIn = false
    @State private var donutLeftAt: Date?
    @State private var month = SpendingView.startOfMonth(Date())
    @State private var transactions: [Transaction] = []
    @State private var previousSpent = 0.0
    /// Last month's purchases, so the wheel can compare month-to-date the way the Mac does.
    @State private var previousRows: [Transaction] = []
    @State private var isLoading = false
    @State private var loaded = false
    @State private var error: String?
    @State private var selected: String?
    @State private var showAdd = false
    @State private var showWallet = false
    @State private var detail: Transaction?
    @State private var sheet: SpendSheet?
    @Namespace private var zoom
    @State private var showAllIn: Set<String> = []
    @State private var budgets: [BudgetLine] = []
    @State private var budgetsLoaded = false
    @State private var suggestions: [Insights.BudgetItem] = []
    @State private var outflow: Insights.Outflow?
    @State private var budgetDraft: BudgetDraft?
    @State private var accounts: [Account] = []
    @State private var accountsLoaded = false
    /// Switches flipped on this screen, shown right away while they save.
    @State private var ncFlipped: [String: Bool] = [:]
    /// The net cash switches only show while you're editing.
    @State private var editingNC = false
    /// Folio keeps the net cash switches on this phone (account ids switched off).
    @AppStorage("netCashOff") private var netCashOff = ""
    /// Your newest transactions overall, for "Recent transactions" while you're on this month.
    @State private var latest: [Transaction] = []
    @State private var showAllExcluded = false
    /// Which row the open detail zooms out of (a transaction can be in Recent and in its category).
    @State private var detailZoom = ""
    /// Purchases from the last 60 days with no category, and the prompt that sorts them.
    @State private var uncategorized: [Transaction] = []
    @State private var sortBatch: SortBatch?

    struct SortBatch: Identifiable {
        let id = UUID()
        let items: [Transaction]
    }

    enum SpendSheet: String, Identifiable { case spent, budget, netCash; var id: String { rawValue } }

    /// The lines the budget editor opens with.
    struct BudgetDraft: Identifiable {
        let id = UUID()
        let lines: [BudgetLine]
    }

    struct Slice: Identifiable {
        let id: String
        let value: Double
        let color: Color
        let symbol: String
    }

    // MARK: Derived

    private static func startOfMonth(_ d: Date) -> Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: d)) ?? d
    }

    private var isCurrentMonth: Bool { Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month) }

    private static func countsAsSpending(_ t: Transaction) -> Bool {
        !t.isExcluded && !t.category.lowercased().contains("transfer")
    }

    private var expenses: [Transaction] { transactions.filter { $0.isDebit && Self.countsAsSpending($0) } }
    /// Out-of-pocket purchases the customer excluded: still shown, crossed out, and left out of every total.
    private var excludedRows: [Transaction] {
        transactions.filter { $0.isDebit && $0.isExcluded && !$0.category.lowercased().contains("transfer") }.sorted { $0.date > $1.date }
    }

    private var spent: Double { expenses.reduce(0) { $0 + $1.doubleAmount } }

    private var slices: [Slice] {
        Dictionary(grouping: expenses, by: \.category)
            .map { name, rows in
                let s = Categories.style(name)
                return Slice(id: name, value: rows.reduce(0) { $0 + $1.doubleAmount }, color: s.color, symbol: s.symbol)
            }
            .sorted { $0.value > $1.value }
    }

    /// Every category with spending, then any budgeted category with nothing spent yet, so each target is visible.
    /// A budgeted "Other" shows everything that counts toward it, so its amount matches its bar.
    private var categoryRows: [Slice] {
        var list = slices
        let have = Set(list.map(\.id))
        for b in budgetLines where !have.contains(b.category) {
            let s = Categories.style(b.category)
            list.append(Slice(id: b.category, value: 0, color: s.color, symbol: s.symbol))
        }
        guard otherCatchAll else { return list }
        return list.map { s in
            s.id == "Other" ? Slice(id: s.id, value: rows(in: s.id).reduce(0) { $0 + $1.doubleAmount }, color: s.color, symbol: s.symbol) : s
        }
    }

    /// True when the budget has an "Other" line, which covers every category without its own target.
    private var otherCatchAll: Bool { budgetNames.contains("Other") }

    /// The month's purchases in a category row (a budgeted "Other" also takes everything without its own target).
    private func rows(in category: String) -> [Transaction] {
        if category == "Other" && otherCatchAll {
            return expenses.filter { $0.category == "Other" || !budgetNames.contains($0.category) }
        }
        return expenses.filter { $0.category == category }
    }

    // MARK: Budget

    private var hasBudget: Bool { !budgets.isEmpty }
    private var budgetNames: Set<String> { Set(budgets.map(\.category)) }

    /// Each target with what was spent against it in the month on screen, worked out from the same purchases listed
    /// below, so a bar never disagrees with the amount beside it.
    private var budgetLines: [BudgetLine] {
        #if PERSONAL
        // The Mac's own figures for this month, which leave out reimbursed work purchases.
        if isCurrentMonth { return budgets }
        #endif
        return BudgetLine.measured(budgets, against: expenses)
    }

    private func line(for category: String) -> BudgetLine? { budgetLines.first { $0.category == category } }

    private static func barColor(_ spent: Double, _ total: Double) -> Color {
        guard total > 0 else { return .gray }
        let f = spent / total
        return f > 1 ? .red : f > 0.85 ? .orange : .green
    }

    private var daysLeft: Int {
        let cal = Calendar.current
        let days = cal.range(of: .day, in: .month, for: Date())?.count ?? 30
        return max(1, days - cal.component(.day, from: Date()) + 1)
    }

    /// Opens the budget editor. With no budget yet it starts filled in with Folio's draft, so you only review and save.
    private func editBudget() {
        if hasBudget { budgetDraft = BudgetDraft(lines: budgets); return }
        budgetDraft = BudgetDraft(lines: suggestions.map {
            BudgetLine(id: $0.category, category: $0.category, monthlyAmount: $0.amount.rounded(), spent: 0)
        })
    }

    // MARK: Body

    var body: some View {
        Group {
            if embedded { core } else { NavigationStack { core } }
        }
        .onAppear {
            if transactions.isEmpty, let initial, !initial.isEmpty { transactions = initial; loaded = true }
        }
        .task(id: month) { await load() }
        .task { await loadBudget() }
        .task { await loadAccounts() }
        .task { await loadLatest() }
        .task { await checkUncategorized(prompt: true) }
        .onReceive(NotificationCenter.default.publisher(for: .budgetsChanged)) { _ in Task { await loadBudget() } }
    }

    private var core: some View {
            ZStack {
                Wash(tone: .spending)
                ScrollView {
                    VStack(spacing: 14) {
                        monthPicker
                        if !uncategorized.isEmpty { sortCard.transition(.opacity.combined(with: .scale(scale: 0.97))) }
                        if let error { ErrorBanner(message: error) { Task { await reloadAll() } } }
                        if loaded && expenses.isEmpty && error == nil {
                            // Early in a month there's no spending yet, but your budget still matters most.
                            if hasBudget { budgetCard.flowIn(0) }
                            if hasNetCash { netCashCard.flowIn(0) }
                            EmptyStateCard(
                                symbol: "chart.pie",
                                title: isCurrentMonth ? "Nothing spent yet" : "No spending this month",
                                message: "Purchases from your accounts show up here, grouped by category."
                            )
                            #if !PERSONAL
                            Button { showAdd = true } label: {
                                Label("Add transaction", systemImage: "plus")
                                    .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
                            }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            #endif
                            if !hasBudget && isCurrentMonth && budgetsLoaded { budgetSetupCard }
                            if !recentRows.isEmpty { recentCard.flowIn() }
                            if !excludedShown.isEmpty { excludedCard.flowIn() }
                        } else if !loaded && expenses.isEmpty && error == nil {
                            LoadingSkeleton()
                        } else if !expenses.isEmpty {
                            TileButton(zoom: SpendSheet.spent.id) { sheet = .spent } content: { donutCard }.flowIn(0)
                            if hasBudget { budgetCard.flowIn(1) }
                            if hasNetCash { netCashCard.flowIn(1) }
                            categoriesCard
                            if !hasBudget && isCurrentMonth && budgetsLoaded { budgetSetupCard.flowIn() }
                            AskFolioButton(title: "Ask Folio where my money went", question: "Where is my money going this month compared with usual, and where could I realistically cut back?")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !recentRows.isEmpty { recentCard.flowIn() }
                            if !excludedShown.isEmpty { excludedCard.flowIn() }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .folioRefresh { await reloadAll() }
            }
            .titledUnlessEmbedded("Spending", embedded: embedded)
            .toolbar {
                #if !PERSONAL
                if active {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add")
                    }
                }
                #else
                if !embedded || active {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showWallet = true } label: { Image(systemName: "wallet.pass") }.accessibilityLabel("Add from Wallet screenshots")
                    }
                }
                #endif
                if !embedded || active { ToolbarItem(placement: .topBarTrailing) { ProfileMenu() } }
            }
            .sheet(isPresented: $showAdd) { AddTransactionSheet { Task { await reloadAll() } } }
            #if PERSONAL
            .sheet(isPresented: $showWallet, onDismiss: { Task { await reloadAll() } }) { WalletImportSheet() }
            #endif
            .environment(\.zoomNamespace, zoom)
            .sheet(item: $detail) { t in
                TransactionDetailView(transaction: t, all: transactions) { Task { await reloadAll() } }
                    .zoomed(from: detailZoom.isEmpty ? t.id : detailZoom, in: zoom)
            }
            .sheet(item: $sheet) { kind in summarySheet(kind).zoomed(from: kind.id, in: zoom) }
            .sheet(item: $sortBatch) { b in
                CategorizeSheet(items: b.items) { Task { await reloadAll() } }
            }
            .sheet(item: $budgetDraft) { d in
                EditBudgetSheet(lines: d.lines, suggestions: suggestions, outflow: outflow) {
                    NotificationCenter.default.post(name: .budgetsChanged, object: nil)
                }
            }
            .sensoryFeedback(.selection, trigger: month)
    }

    // MARK: Pieces

    private var monthPicker: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36) }
                .disabled(isCurrentMonth)
        }
        .padding(.horizontal, 4)
    }

    /// Excluded purchases: still drawn on the wheel, as the thin dark arc outside their category (same as the Mac), never counted in "Spent".
    private var excludedTotal: Double { excludedRows.reduce(0) { $0 + $1.doubleAmount } }

    /// Every category's full cost (what you kept plus what you excluded), with how much of it was yours. Drives the wheel.
    /// Same as the Mac: the 8 biggest categories, then everything else as one gray "Other" slice.
    private var wheelSlices: [SpendWheel.Slice] { groupedWheel.slices }
    private var groupedWheel: (slices: [SpendWheel.Slice], rest: [String]) {
        let all = allWheelSlices, top = 8
        guard all.count > top + 1 else { return (all, []) }
        let named = all.filter { $0.id != "Other" }, head = Array(named.prefix(top))
        let tail = all.filter { s in !head.contains { $0.id == s.id } }
        let other = SpendWheel.Slice(id: "Other", total: tail.reduce(0) { $0 + $1.total }, mine: tail.reduce(0) { $0 + $1.mine }, color: Color(hex: 0x8E8E93))
        return (head + [other], tail.map(\.id))
    }
    /// The wheel's slice for the category picked in the list (a small category lights up "Other").
    private var wheelSelected: String? {
        guard let selected else { return nil }
        let g = groupedWheel
        if g.slices.contains(where: { $0.id == selected }) && !g.rest.contains(selected) { return selected }
        return g.rest.contains(selected) ? "Other" : nil
    }
    /// Your own spend vs last month, the Mac's way: this month so far against last month through the same day.
    private func wheelChange(_ focus: SpendWheel.Slice?) -> Double? {
        let day = isCurrentMonth ? Calendar.current.component(.day, from: Date()) : 31
        let cats: [String]? = focus.map { $0.id == "Other" && !groupedWheel.rest.isEmpty ? groupedWheel.rest : [$0.id] }
        let was = previousRows.filter { t in
            (Int(t.date.dropFirst(8).prefix(2)) ?? 99) <= day && (cats.map { $0.contains(t.category) } ?? true)
        }.reduce(0) { $0 + $1.doubleAmount }
        let now = focus?.mine ?? spent
        guard was > 0, now > 0 || focus != nil else { return nil }
        return now / was - 1
    }
    private var allWheelSlices: [SpendWheel.Slice] {
        let all = expenses + excludedRows
        return Dictionary(grouping: all, by: \.category)
            .map { name, rows in
                SpendWheel.Slice(id: name,
                                 total: rows.reduce(0) { $0 + $1.doubleAmount },
                                 mine: rows.filter { !$0.isExcluded }.reduce(0) { $0 + $1.doubleAmount },
                                 color: Categories.style(name).color)
            }
            .filter { $0.total > 0 }
            .sorted { $0.total > $1.total }
    }

    private var donutCard: some View {
        let list = wheelSlices
        let focus = list.first { $0.id == wheelSelected }
        // "$X of your $Y total was excluded", for the whole month or just the slice you picked.
        let excl = focus.map { $0.total - $0.mine } ?? excludedTotal
        let whole = focus?.total ?? (spent + excludedTotal)
        return Card {
            VStack(spacing: 14) {
                SpendWheel(slices: list, selected: wheelSelected, showsCenter: false)
                // A new month (or a different set of categories) gets a fresh chart.
                .id(chartKey(list))
                .frame(height: 260)
                .scaleEffect(donutIn ? 1 : 0.7)
                .rotationEffect(.degrees(donutIn ? 0 : -110))
                .opacity(donutIn ? 1 : 0)
                .onAppear {
                    guard active else { return }
                    if Replay.due(donutLeftAt) { Replay.restart(reset: { donutIn = false }, run: spinIn) }
                    else if !donutIn { spinIn() }
                }
                .onDisappear { donutLeftAt = Date() }
                .onChange(of: active) { _, now in if now { donutIn = false; spinIn() } }
                .overlay {
                    // Same middle as the Mac's wheel: your spend, what it's out of, and the change vs last month
                    let pct = wheelChange(focus), up = (pct ?? 0) > 0.005, down = (pct ?? 0) < -0.005
                    let tint: Color = up ? .down : down ? .up : .secondary
                    let prev = (Calendar.current.date(byAdding: .month, value: -1, to: month) ?? month).formatted(.dateTime.month(.abbreviated))
                    VStack(spacing: 2) {
                        CountUpText(value: focus?.mine ?? spent)
                            .font(.system(size: 28, weight: .bold)).monospacedDigit()
                            .minimumScaleFactor(0.6).lineLimit(1)
                            .sensitive()
                        Text(focus.map { "\($0.id) · yours" } ?? "your spend")
                            .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        Text("of \(money(focus?.total ?? (spent + excludedTotal))) total")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            .sensitive()
                        if let pct, pct.isFinite {
                            Text("\(up ? "▲ " : down ? "▼ " : "")\(Int((abs(pct) * 100).rounded()))% vs \(prev)")
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(tint)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(tint.opacity(0.13), in: Capsule())
                                .padding(.top, 3)
                        }
                    }
                    .frame(width: 128)
                    .allowsHitTesting(false)
                    .animation(.snappy, value: selected)
                }
                if excl > 0.005 {
                    HStack(spacing: 8) {
                        // The little dark arc, so the legend matches the wheel.
                        Capsule().fill(Color.primary.opacity(0.72)).frame(width: 16, height: 4)
                        Text("\(money(excl)) of your \(money(whole)) \(focus.map { "\($0.id) " } ?? "")total was excluded")
                            .font(.caption).foregroundStyle(.secondary).sensitive()
                            .multilineTextAlignment(.leading)
                    }
                    .animation(.snappy, value: selected)
                }
                if isCurrentMonth, spent > 0 { paceView }
            }
        }
    }

    /// "On pace for $X this month", same as the Mac: what you've spent so far, stretched over the whole month.
    private var paceView: some View {
        let cal = Calendar.current, now = Date()
        let day = cal.component(.day, from: now), days = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        let projected = spent / Double(max(day, 1)) * Double(days)
        let top = max(projected, spent) * 1.04, blue = Color(hex: 0x2A78D6)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("On pace for").font(.footnote).foregroundStyle(.secondary)
                Text(money(projected)).font(.title3.weight(.bold)).foregroundStyle(blue).monospacedDigit().sensitive()
                    .contentTransition(.numericText())
                Text("this month").font(.footnote).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.18))
                    Capsule().fill(blue.opacity(0.28)).frame(width: g.size.width * min(1, projected / top))
                    Capsule().fill(blue).frame(width: g.size.width * min(1, spent / top))
                }
            }
            .frame(height: 9)
            Text("\(money(spent)) so far · day \(day) of \(days) · \(spent / Double(max(day, 1)), format: .currency(code: "USD"))/day")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().sensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }

    private func chartKey(_ list: [SpendWheel.Slice]) -> String {
        "\(month.timeIntervalSince1970)|" + list.map(\.id).joined(separator: ",")
    }

    private func spinIn() {
        withAnimation(Motion.bouncy.delay(0.1)) { donutIn = true }
    }

    /// The one number people check most: how much is left this month, and what that means per day.
    private var budgetCard: some View {
        let lines = budgetLines
        let total = lines.reduce(0) { $0 + $1.monthlyAmount }
        let used = lines.reduce(0) { $0 + $1.spent }
        let left = total - used
        let over = lines.filter { $0.spent > $0.monthlyAmount }.count
        let pace: String = {
            let s: String
            if isCurrentMonth {
                s = left > 0
                    ? "About \(money(left / Double(daysLeft))) a day for the next \(daysLeft) day\(daysLeft == 1 ? "" : "s")"
                    : "\(daysLeft) day\(daysLeft == 1 ? "" : "s") left in the month"
            } else {
                s = "Spent \(money(used)) of \(money(total))"
            }
            return s
        }()
        return TileButton(zoom: SpendSheet.budget.id) { sheet = .budget } content: {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        Text(isCurrentMonth ? "Budget" : "\(month.formatted(.dateTime.month(.wide))) budget")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        CountingText(money(abs(left)))
                            .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(left < 0 ? Color.down : .primary)
                            .sensitive()
                        CountingText(left >= 0
                                     ? (isCurrentMonth ? "left of \(money(total))" : "under a \(money(total)) budget")
                                     : "over a \(money(total)) budget")
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                            .sensitive()
                    }
                    ProgressBar(fraction: total > 0 ? used / total : 0, color: Self.barColor(used, total))
                    HStack(spacing: 0) {
                        CountingText(pace).foregroundStyle(.secondary)
                        if over > 0 { Text(" · \(over) categor\(over == 1 ? "y" : "ies") over").foregroundStyle(Color.down) }
                    }
                    .font(.caption).lineLimit(1).minimumScaleFactor(0.8).sensitive()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Edit") { editBudget() }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 14).padding(.trailing, 16)
        }
    }

    /// Shown when there's no budget yet: one tap opens the editor already filled in from your usual spending.
    private var budgetSetupCard: some View {
        let drafted = suggestions.reduce(0) { $0 + $1.amount }
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Set a monthly budget", systemImage: "target").font(.headline)
                CountingText(suggestions.isEmpty
                     ? "Pick a target for each category, and every category here shows what's left as you spend."
                     : "Folio drafted \(money(drafted)) a month from what you usually spend. Review it, change anything, and save.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { editBudget() } label: {
                    Text(suggestions.isEmpty ? "Start a budget" : "Review my budget")
                        .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                AskFolioButton(title: "Have Ask Folio build it", question: "Build me a complete monthly budget from my income and what I usually spend. Keep it realistic and leave room to save.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Net cash

    /// Checking and savings (what you could spend today), the same accounts the Net cash widget uses.
    private var cashAccounts: [Account] {
        accounts.filter { $0.group == .cash || $0.group == .savings }.sorted { $0.currentBalance > $1.currentBalance }
    }
    private var cardAccounts: [Account] {
        accounts.filter { $0.group == .credit }.sorted { $0.currentBalance > $1.currentBalance }
    }
    private func sum(_ list: [Account]) -> Double { list.filter(counts).reduce(0) { $0 + NSDecimalNumber(decimal: $1.currentBalance).doubleValue } }
    private var cashTotal: Double { sum(cashAccounts) }
    private var cardsOwed: Double { sum(cardAccounts) }

    /// Whether an account is switched on for net cash. Folio Desktop: the Mac's switch (same on both). Folio: kept on this phone.
    private func counts(_ a: Account) -> Bool {
        if let flipped = ncFlipped[a.id] { return flipped }
        #if PERSONAL
        return a.inNetCash ?? true
        #else
        return !netCashOff.split(separator: ",").contains { String($0) == a.id }
        #endif
    }

    private func setCounts(_ a: Account, _ on: Bool) {
        withAnimation(.smooth) { ncFlipped[a.id] = on }
        #if PERSONAL
        Task { let _: AnyDecodable? = try? await auth.withFreshToken(.setNetCash([a.id: on])) }
        #else
        var off = Set(netCashOff.split(separator: ",").map(String.init))
        if on { off.remove(a.id) } else { off.insert(a.id) }
        netCashOff = off.sorted().joined(separator: ",")
        #endif
    }
    private var netCash: Double { cashTotal - cardsOwed }
    private var hasNetCash: Bool { !cashAccounts.isEmpty || !cardAccounts.isEmpty }

    /// What's really yours to spend right now: cash and savings once every card is paid off. Tap for each account.
    private var netCashCard: some View {
        TileButton(zoom: SpendSheet.netCash.id) { sheet = .netCash } content: {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        Text("Net cash").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                        Spacer()
                        Text("Today").font(.caption).foregroundStyle(.tertiary)
                    }
                    CountingText((netCash < 0 ? "−" : "") + money(abs(netCash)))
                        .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(netCash < 0 ? Color.down : .primary)
                        .contentTransition(.numericText())
                        .sensitive()
                    HStack(spacing: 14) {
                        Label { CountingText(money(cashTotal)).sensitive() } icon: { Image(systemName: AccountGroup.cash.symbol).foregroundStyle(AccountGroup.cash.color) }
                        Label { CountingText("−" + money(cardsOwed)).sensitive() } icon: { Image(systemName: AccountGroup.credit.symbol).foregroundStyle(AccountGroup.credit.color) }
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                    // Cash vs. what's owed on cards, as one bar: the blue part is what's left once cards are paid.
                    let whole = max(cashTotal, cardsOwed, 1)
                    ProgressBar(fraction: max(0, netCash) / whole, color: netCash >= 0 ? AccountGroup.cash.color : Color.down)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
    }

    private var netCashSheet: some View {
        BreakdownSheet(
            title: "Net cash", headline: (netCash < 0 ? "−" : "") + money(abs(netCash)),
            caption: netCash >= 0 ? "Left in cash if you paid off every card today" : "Your cards owe more than you have in cash",
            tone: .spending,
            footnote: "Checking and savings minus what's owed on credit cards. Tap Edit to choose which accounts count\(isPersonal ? "; your Mac uses the same choices." : ".")"
        ) {
            VStack(spacing: 14) {
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(netCashSummary) { row in
                            BreakdownRowView(row: row)
                            if row.id != netCashSummary.last?.id { Divider().padding(.leading, 62) }
                        }
                    }
                }
                HStack {
                    Text(editingNC ? "Switch an account off to leave it out" : "Accounts counted in net cash").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button(editingNC ? "Done" : "Edit") { withAnimation(.smooth) { editingNC.toggle() } }
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 4)
                if !cashAccounts.isEmpty { switchList("Cash and savings", cashAccounts, owed: false) }
                if !cardAccounts.isEmpty { switchList("Credit cards", cardAccounts, owed: true) }
            }
        }
        .onDisappear { editingNC = false }
    }

    private var isPersonal: Bool {
        #if PERSONAL
        true
        #else
        false
        #endif
    }

    private var netCashSummary: [BreakdownRow] {
        [
                BreakdownRow(symbol: AccountGroup.cash.symbol, color: AccountGroup.cash.color, title: "Cash and savings", value: money(cashTotal),
                             fraction: cashTotal / max(cashTotal, cardsOwed, 1)),
                BreakdownRow(symbol: AccountGroup.credit.symbol, color: AccountGroup.credit.color, title: "Credit card balances", value: "−" + money(cardsOwed),
                             fraction: cardsOwed / max(cashTotal, cardsOwed, 1), valueColor: cardsOwed > 0 ? Color.down : nil),
                BreakdownRow(symbol: netCash >= 0 ? "equal.circle.fill" : "exclamationmark.triangle.fill", color: netCash >= 0 ? .green : .orange,
                             title: "Net cash", value: (netCash < 0 ? "−" : "") + money(abs(netCash)), valueColor: netCash >= 0 ? Color.up : Color.down),
        ]
    }

    /// Each account with its balance and an on/off switch for whether it counts.
    private func switchList(_ title: String, _ list: [Account], owed: Bool) -> some View {
        VStack(spacing: 8) {
            SectionTitle(title, trailing: editingNC ? "Counts" : nil)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(list) { a in
                        let on = counts(a)
                        let v = NSDecimalNumber(decimal: a.currentBalance).doubleValue
                        HStack(spacing: 12) {
                            IconBadge(symbol: a.group.symbol, color: a.group.color, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name).font(.body).lineLimit(1)
                                Text((owed ? "−" : "") + money(abs(v), cents: true)).font(.caption).monospacedDigit()
                                    .foregroundStyle(owed && on ? Color.down : .secondary).sensitive()
                            }
                            Spacer(minLength: 8)
                            if editingNC {
                                Toggle("Count \(a.name)", isOn: Binding(get: { on }, set: { setCounts(a, $0) }))
                                    .labelsHidden().tint(.green)
                                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                            } else if !on {
                                Text("Left out").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .opacity(on ? 1 : 0.5)
                        .animation(.smooth, value: on)
                        if a.id != list.last?.id { Divider().padding(.leading, 62) }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: ncFlipped)
    }

    // MARK: Summary sheets

    /// Closes a breakdown, then opens the budget editor once it has gone.
    private func handOffToEditor() {
        sheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editBudget() }
    }

    @ViewBuilder private func summarySheet(_ kind: SpendSheet) -> some View {
        let monthName = month.formatted(.dateTime.month(.wide))
        switch kind {
        case .netCash:
            netCashSheet
        case .budget:
            BudgetBreakdown(budgets: budgetLines, month: month) { handOffToEditor() }
        case .spent:
            let list = slices
            let change: String? = previousSpent > 0 ? {
                let c = (spent - previousSpent) / previousSpent
                return "\(Int((abs(c) * 100).rounded()))% \(c <= 0 ? "less" : "more") than last month"
            }() : nil
            BreakdownSheet(
                title: "Spent in \(monthName)", headline: money(spent), caption: change, tone: .spending,
                sections: [BreakdownSection(title: "By category", rows: list.map { s in
                    BreakdownRow(symbol: s.symbol, color: s.color, title: s.id,
                                 subtitle: "\(expenses.filter { $0.category == s.id }.count) transaction\(expenses.filter { $0.category == s.id }.count == 1 ? "" : "s") · \(Int((s.value / max(spent, 1) * 100).rounded()))% of spending",
                                 value: money(s.value), fraction: s.value / max(spent, 1))
                })],
                footnote: "Transfers and excluded transactions aren't counted."
            )
        }
    }

    // MARK: Categories

    private var categoriesCard: some View {
        let list = categoryRows
        let top = list.first?.value ?? 1
        return VStack(spacing: 8) {
            HStack {
                Text("Categories").font(.title3.bold())
                Spacer()
                if hasBudget {
                    Button { editBudget() } label: {
                        Label("Edit budget", systemImage: "slider.horizontal.3").font(.subheadline.weight(.semibold))
                    }
                } else {
                    Text("Tap to see transactions").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(list) { s in
                        VStack(spacing: 0) {
                            categoryRow(s, top: top)
                            if selected == s.id { transactionList(for: s) }
                        }
                        if s.id != list.last?.id { Divider().padding(.leading, 64) }
                    }
                }
                .compositingGroup()
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .sensoryFeedback(.selection, trigger: selected)
        }
        .flowIn()
    }

    private func budgetCaption(_ b: BudgetLine) -> String {
        let left = b.monthlyAmount - b.spent
        let base = left >= 0 ? "\(money(left)) left of \(money(b.monthlyAmount))" : "\(money(-left)) over \(money(b.monthlyAmount))"
        return b.category == "Other" ? base + " · covers the rest" : base
    }

    private func categoryRow(_ s: Slice, top: Double) -> some View {
        let open = selected == s.id
        let b = line(for: s.id)
        return Button {
            withAnimation(Motion.spring) { selected = open ? nil : s.id }
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: s.symbol, color: s.color, size: 36)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(s.id).font(.body).lineLimit(1)
                        Spacer(minLength: 8)
                        CountingText(money(s.value)).font(.body.weight(.semibold)).monospacedDigit().sensitive()
                    }
                    if let b {
                        // Budgeted: the bar is spending against its limit, green → orange → red.
                        ProgressBar(fraction: b.monthlyAmount > 0 ? b.spent / b.monthlyAmount : 0, color: Self.barColor(b.spent, b.monthlyAmount))
                        CountingText(budgetCaption(b))
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(b.spent > b.monthlyAmount ? Color.down : .secondary)
                            .sensitive()
                    } else {
                        GeometryReader { geo in
                            Capsule().fill(s.color.opacity(0.18))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(s.color).frame(width: max(6, geo.size.width * s.value / max(top, 0.01)))
                                }
                        }
                        .frame(height: 6)
                        if hasBudget {
                            Text(otherCatchAll && s.id != "Other" ? "Counts toward Other" : "No budget")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(open ? s.color.opacity(0.08) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// This category's transactions for the month, kept inside the same tile: the first six, then "Show all".
    private func transactionList(for s: Slice) -> some View {
        let rows = self.rows(in: s.id).sorted { $0.date > $1.date }
        let expanded = showAllIn.contains(s.id)
        let shown = expanded ? rows : Array(rows.prefix(6))
        return VStack(spacing: 0) {
            HStack {
                Text(rows.isEmpty ? "Nothing spent here yet in \(month.formatted(.dateTime.month(.wide)))"
                                  : "\(rows.count) transaction\(rows.count == 1 ? "" : "s") in \(month.formatted(.dateTime.month(.wide)))")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if !rows.isEmpty {
                    CountingText(money(s.value, cents: true)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit().sensitive()
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, rows.isEmpty ? 12 : 6)

            ForEach(shown) { t in
                Divider().padding(.leading, 16)
                Button { Haptic.tap(); detailZoom = t.id; detail = t } label: {
                    HStack(spacing: 10) {
                        Text(parseDay(t.date)?.formatted(.dateTime.month(.abbreviated).day()) ?? t.date)
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(width: 46, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.displayName).font(.subheadline).lineLimit(1).minimumScaleFactor(0.85)
                            if t.isPending { Text("Pending").font(.caption2).foregroundStyle(.orange) }
                        }
                        Spacer(minLength: 8)
                        CountingText(money(t.doubleAmount, cents: true))
                            .font(.subheadline.weight(.medium)).monospacedDigit().sensitive()
                            .frame(minWidth: 76, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.quaternary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .zoomSource(t.id, in: zoom)
            }

            if rows.count > 6 {
                Divider().padding(.leading, 16)
                Button {
                    withAnimation(Motion.spring) {
                        if expanded { showAllIn.remove(s.id) } else { showAllIn.insert(s.id) }
                    }
                } label: {
                    Text(expanded ? "Show less" : "Show all \(rows.count)")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: expanded)
            }
        }
        .background(s.color.opacity(0.05))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Where the recent lists come from: the latest overall on this month, or the month itself on an earlier month.
    private var recentSource: [Transaction] {
        (isCurrentMonth && !latest.isEmpty ? latest : transactions).sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }
    /// Your 10 newest transactions that count. Excluded ones have their own list below.
    private var recentRows: [Transaction] { Array(recentSource.filter { !$0.isExcluded }.prefix(10)) }
    /// Your 10 newest excluded purchases.
    private var recentExcluded: [Transaction] { Array(recentSource.filter { $0.isExcluded && $0.isDebit }.prefix(10)) }

    private var recentCard: some View {
        RecentTransactionsCard(rows: recentRows, zoom: zoom) { t in detailZoom = RecentTransactionsCard.zoomID(t); detail = t }
    }

    private var excludedShown: [Transaction] { showAllExcluded ? excludedRows : recentExcluded }

    private var excludedCard: some View {
        let list = excludedShown
        return VStack(spacing: 8) {
            SectionTitle(showAllExcluded ? "Excluded in \(month.formatted(.dateTime.month(.wide)))" : "Recently excluded",
                         trailing: showAllExcluded ? "Not counted in spending" : "Last \(list.count) · not counted")
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(list) { t in
                        Button { Haptic.tap(); detailZoom = t.id; detail = t } label: {
                            TransactionRow(transaction: t)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableRowStyle())
                        .zoomSource(t.id, in: zoom)
                        if t.id != list.last?.id { Divider().padding(.leading, 66) }
                    }
                    if !excludedRows.isEmpty {
                        Divider().padding(.leading, 16)
                        Button { withAnimation(.smooth) { showAllExcluded.toggle() } } label: {
                            Text(showAllExcluded ? "Show the last 10" : "All \(excludedRows.count) excluded in \(month.formatted(.dateTime.month(.wide)))")
                                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        }
                        .buttonStyle(PressableRowStyle())
                    }
                }
            }
        }
    }

    // MARK: Data

    private func shift(_ delta: Int) {
        selected = nil
        showAllIn = []
        withAnimation(.smooth) {
            month = Calendar.current.date(byAdding: .month, value: delta, to: month) ?? month
        }
    }

    private func range(for start: Date) -> (String, String) {
        let end = Calendar.current.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? start
        return (dayString(start), dayString(end))
    }

    private func reloadAll() async {
        async let a: Void = load()
        async let b: Void = loadBudget()
        async let c: Void = loadAccounts()
        async let d: Void = loadLatest()
        async let e: Void = checkUncategorized(prompt: false)
        _ = await (a, b, c, d, e)
    }

    /// Finds purchases with no category. Coming into Spending, new ones open the sorting prompt (once per launch);
    /// anything left stays as a card at the top of the page.
    private func checkUncategorized(prompt: Bool) async {
        let to = Date()
        let from = Calendar.current.date(byAdding: .day, value: -60, to: to) ?? to
        guard let r: TransactionsResponse = try? await auth.withFreshToken(.transactions(from: dayString(from), to: dayString(to), limit: 500)) else { return }
        let all = r.transactions.filter(\.needsCategory).sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        withAnimation(.smooth) { uncategorized = all }
        guard prompt, sortBatch == nil, detail == nil, sheet == nil, budgetDraft == nil, !showAdd else { return }
        let due = CategorizePrompt.due(in: all)
        guard !due.isEmpty else { return }
        CategorizePrompt.markAsked(due)
        try? await Task.sleep(for: .milliseconds(500))   // let the page land first
        sortBatch = SortBatch(items: all)
    }

    /// "3 purchases need a category": stays until they're sorted, and opens the same prompt.
    private var sortCard: some View {
        TileButton(gentle: true) { sortBatch = SortBatch(items: uncategorized) } content: {
            Card {
                HStack(spacing: 12) {
                    IconBadge(symbol: "tag.fill", color: .orange, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(uncategorized.count == 1 ? "1 purchase needs a category" : "\(uncategorized.count) purchases need a category")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text("Sort them so your spending adds up").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
    }

    /// The last 90 days, so early in a month both recent lists (counted and excluded) are still full.
    private func loadLatest() async {
        let to = Date()
        let from = Calendar.current.date(byAdding: .day, value: -90, to: to) ?? to
        if let r: TransactionsResponse = try? await auth.withFreshToken(.transactions(from: dayString(from), to: dayString(to), limit: 500)) {
            withAnimation(.smooth) { latest = r.transactions }
        }
    }

    /// Balances for the Net cash tile. Failing quietly just hides the tile.
    private func loadAccounts() async {
        if let r: AccountsResponse = try? await auth.withFreshToken(.accounts) {
            withAnimation(.smooth) { accounts = r.accounts.filter { !$0.isHidden } }
        }
        accountsLoaded = true
    }

    private func load() async {
        isLoading = true
        error = nil
        let (from, to) = range(for: month)
        let prevStart = Calendar.current.date(byAdding: .month, value: -1, to: month) ?? month
        let (pFrom, pTo) = range(for: prevStart)
        do {
            async let current: TransactionsResponse = auth.withFreshToken(.transactions(from: from, to: to, limit: 500))
            async let previous: TransactionsResponse = auth.withFreshToken(.transactions(from: pFrom, to: pTo, limit: 500))
            let (c, p) = try await (current, previous)
            withAnimation(.smooth) {
                transactions = c.transactions
                previousRows = p.transactions.filter { $0.isDebit && Self.countsAsSpending($0) }
                previousSpent = previousRows.reduce(0) { $0 + $1.doubleAmount }
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
        loaded = true
    }

    /// Targets, plus Folio's draft for when there isn't a budget yet. Neither failing blocks the page.
    private func loadBudget() async {
        async let bud: BudgetsResponse = auth.withFreshToken(.budgets)
        async let ins: Insights = auth.withFreshToken(.insights)
        if let b = try? await bud { withAnimation(.smooth) { budgets = b.budgets } }
        if let i = try? await ins { suggestions = i.budget.items; outflow = i.outflow }
        budgetsLoaded = true
    }
}

extension BudgetLine {
    /// Targets with "spent" worked out from the given purchases. A budgeted "Other" takes everything without its own target.
    static func measured(_ lines: [BudgetLine], against expenses: [Transaction]) -> [BudgetLine] {
        let names = Set(lines.map(\.category))
        return lines.map { b in
            let rows = b.category == "Other"
                ? expenses.filter { $0.category == "Other" || !names.contains($0.category) }
                : expenses.filter { $0.category == b.category }
            return BudgetLine(id: b.id, category: b.category, monthlyAmount: b.monthlyAmount, spent: rows.reduce(0) { $0 + $1.doubleAmount })
        }
    }
}
