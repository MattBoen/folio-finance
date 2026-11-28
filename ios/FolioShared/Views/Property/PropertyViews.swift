import SwiftUI

// MARK: - Shared by both apps

/// Equity, who owns how much, loan-to-value, debt-to-equity, and where the next payment goes (tap it for the split).
struct HomeEquityCard: View {
    let home: HomeSummary?
    var edit: () -> Void
    @State private var showSplit = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Equity & mortgage").font(.headline)
                    Spacer()
                    Button(home?.mortgage == true ? "Edit" : "Add mortgage", action: edit)
                        .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                }
                if let h = home, h.mortgage { withMortgage(h) } else { noMortgage }
            }
        }
    }

    private var noMortgage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(money(home?.value ?? 0)).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Color.up).sensitive()
            Text(home?.paidOff == true ? "Paid off: all of the value is your equity."
                 : "No mortgage on file yet, so all of the value counts as equity. Add it from your mortgage statement to see your debt, equity and payments.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func withMortgage(_ h: HomeSummary) -> some View {
        let eq = h.equity ?? 0, own = h.value > 0 ? max(0, min(1, eq / h.value)) : 0
        Text(money(eq)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Color.up).sensitive()
        GeometryReader { g in
            HStack(spacing: 2) { Capsule().fill(Color.up).frame(width: max(4, g.size.width * own)); Capsule().fill(Color.down.opacity(0.75)) }
        }
        .frame(height: 12)
        HStack { Text("You own \(pct(own))"); Spacer(); Text("The bank owns \(pct(1 - own))") }.font(.caption).foregroundStyle(.secondary)
        HStack(spacing: 10) {
            stat("Value", money(h.value)); stat("Mortgage", money(h.balance))
            stat("Loan-to-value", h.ltv.map(pct) ?? "—"); stat("Debt / equity", h.debtToEquity.map { String(format: "%.2f", $0) } ?? "—")
        }
        if let n = h.next {
            Divider()
            Button { withAnimation(.snappy) { showSplit.toggle() } } label: { payment(n) }.buttonStyle(.plain)
        }
        if let y = h.ytd {
            Text("This year\(y.since.map { " since \(shortDay($0))" } ?? ""): \(money(y.principal)) to principal, \(money(y.interest)) interest")
                .font(.caption).foregroundStyle(.secondary).sensitive()
        }
        if let p = h.payoff, let m = h.monthsLeft {
            Text("Paid off \(monthYear(p)) (\(m / 12) yr \(m % 12) mo) · \(money(h.interestLeft ?? 0)) more interest if you pay as scheduled")
                .font(.caption).foregroundStyle(.secondary).sensitive()
        } else {
            Text("The payment doesn't cover the interest. Check the numbers.").font(.caption).foregroundStyle(.orange)
        }
    }

    private func payment(_ n: HomeSummary.Next) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Next payment · \(shortDay(n.date))").font(.subheadline.weight(.semibold))
                Spacer()
                Text(money(n.total, cents: true)).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(showSplit ? 180 : 0))
            }
            GeometryReader { g in
                let t = max(1, n.total)
                HStack(spacing: 2) {
                    if n.principal > 0 { Capsule().fill(Color.up).frame(width: g.size.width * n.principal / t) }
                    if n.interest > 0 { Capsule().fill(Color.down.opacity(0.75)).frame(width: g.size.width * n.interest / t) }
                    if n.escrow > 0 { Capsule().fill(Color.gray.opacity(0.45)) }
                }
            }
            .frame(height: 10)
            if showSplit {
                row(.up, "Principal", "builds your equity", n.principal, n.total)
                row(Color.down.opacity(0.75), "Interest", "goes to the bank", n.interest, n.total)
                if n.escrow > 0 { row(.gray.opacity(0.45), "Escrow", "taxes + insurance", n.escrow, n.total) }
            }
        }
        .contentShape(Rectangle())
    }

    private func stat(_ l: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(v).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).sensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ c: Color, _ t: String, _ sub: String, _ v: Double, _ total: Double) -> some View {
        HStack {
            Circle().fill(c).frame(width: 8, height: 8)
            Text(t).font(.subheadline)
            Text(sub).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(money(v, cents: true)).font(.subheadline).monospacedDigit().sensitive()
            Text(pct(v / max(1, total))).font(.caption).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
        }
    }
}

private func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }
private func shortDay(_ iso: String) -> String { parseDay(iso)?.formatted(.dateTime.month(.abbreviated).day()) ?? iso }
private func monthYear(_ iso: String) -> String { parseDay(iso)?.formatted(.dateTime.month(.wide).year()) ?? iso }

/// A loan account the mortgage can be linked to.
struct LoanChoice: Identifiable, Hashable { var id: String; var name: String; var balance: Double }

/// The mortgage on a home, typed from the monthly statement, linked to a bank loan, or none.
struct MortgageFormSheet: View {
    enum Mode: String, CaseIterable, Identifiable { case manual = "From my statement", linked = "Bank loan", none = "No mortgage"; var id: String { rawValue } }
    let home: HomeSummary?
    let loans: [LoanChoice]
    var paidOffNow = false
    /// Returns an error message, or nil when saved.
    var onSave: (MortgageInput) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .manual
    @State private var balance = ""
    @State private var rate = ""
    @State private var payment = ""
    @State private var escrow = ""
    @State private var lender = ""
    @State private var day = 1
    @State private var accountId: String?
    @State private var paidOff = false
    @State private var saving = false
    @State private var error: String?

    private var modes: [Mode] { loans.isEmpty ? [.manual, .none] : Mode.allCases }
    private func num(_ s: String) -> Double? { Double(s.filter { $0.isNumber || $0 == "." }) }
    private var canSave: Bool {
        !saving && (mode == .none || ((num(rate) ?? -1) >= 0 && (num(payment) ?? 0) > 0 && (mode == .linked ? accountId != nil : (num(balance) ?? 0) > 0)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $mode.animation(.snappy)) { ForEach(modes) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if mode == .none {
                    Section { Toggle("It's paid off", isOn: $paidOff).tint(.green) } footer: { Text("All of the value counts as equity.") }
                } else {
                    Section {
                        if mode == .linked {
                            Picker("Loan account", selection: $accountId) { ForEach(loans) { l in Text("\(l.name) · \(money(l.balance))").tag(Optional(l.id)) } }
                        } else {
                            field("What you owe today", $balance, "$248,000")
                            field("Lender", $lender, "Optional", keyboard: .default)
                        }
                        field("Interest rate %", $rate, "6.25")
                        field("Principal + interest / mo", $payment, "$1,580")
                        field("Escrow / mo", $escrow, "Taxes + insurance")
                        Stepper("Due on day \(day)", value: $day, in: 1...28)
                    } header: { Text("From your mortgage statement") } footer: {
                        Text(mode == .linked ? "The balance comes from your bank. The rate and payment split each payment into principal and interest."
                             : "A Mortgage account is added to your net worth and goes down on each due date. Update it from a new statement any time.")
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle("Mortgage").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }.disabled(!canSave)
                }
            }
            .onAppear(perform: fill)
        }
    }

    private func fill() {
        accountId = loans.first?.id
        paidOff = paidOffNow
        guard let h = home, h.mortgage else { return }
        mode = h.mode == "linked" && !loans.isEmpty ? .linked : .manual
        if h.mode == "linked" { accountId = h.accountId ?? loans.first?.id } else { balance = String(format: "%.2f", h.balance) }
        rate = h.rate.map { String($0) } ?? ""
        payment = h.payment.map { String(format: "%.2f", $0) } ?? ""
        escrow = (h.escrow ?? 0) > 0 ? String(format: "%.2f", h.escrow ?? 0) : ""
        lender = h.lender ?? ""
        day = h.day ?? 1
    }

    private func field(_ label: String, _ text: Binding<String>, _ hint: String, keyboard: UIKeyboardType = .decimalPad) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 12)
            TextField(hint, text: text).keyboardType(keyboard).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
        }
    }

    private func save() async {
        saving = true; error = nil
        let input = MortgageInput(mode: mode == .manual ? .manual : mode == .linked ? .linked : .none, balance: num(balance), rate: num(rate), payment: num(payment),
                                  escrow: num(escrow) ?? 0, day: day, lender: lender.trimmingCharacters(in: .whitespaces).isEmpty ? nil : lender,
                                  accountId: accountId, paidOff: paidOff)
        if let e = await onSave(input) { error = e } else { dismiss() }
        saving = false
    }
}

#if !PERSONAL

// MARK: - Folio: homes, watches and other things you own

extension Account {
    /// A home, watch or other item Folio tracks (cars are vehicles).
    var isProperty: Bool { type == .other && ["home", "watch", "item"].contains(subtype ?? "") }
}

/// Opens a home/watch/item, or for a mortgage the home it belongs to; anything else shows its transactions.
struct AccountDestination: View {
    let account: Account
    @EnvironmentObject private var auth: AuthManager
    @State private var homeId: String?
    @State private var checked = false

    var body: some View {
        if account.isProperty { PropertyDetailView(accountId: account.id, title: account.name) }
        else if account.type == .loan && (account.subtype ?? "") == "mortgage" {
            Group {
                if let homeId { PropertyDetailView(accountId: homeId, title: account.name) }
                else if checked { AccountTransactionsView(account: account) }
                else { ProgressView() }
            }
            .task {
                let r: PropertyResponse? = try? await auth.withFreshToken(.property(accountId: account.id))
                homeId = r?.property.accountId; checked = true
            }
        } else { AccountTransactionsView(account: account) }
    }
}

struct PropertyDetailView: View {
    let accountId: String
    var title = ""
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var p: Property?
    @State private var loans: [LoanChoice] = []
    @State private var error: String?
    @State private var setting = false
    @State private var editing = false
    @State private var mortgage = false
    @State private var confirmDelete = false

    var body: some View {
        ZStack {
            Wash(tone: .assets)
            ScrollView {
                VStack(spacing: 14) {
                    if let error { ErrorBanner(message: error) { Task { await load() } } }
                    if let p {
                        valueCard(p).flowIn(0)
                        if p.kind == "home" {
                            autoCard(p).flowIn(1)
                            HomeEquityCard(home: p.home) { mortgage = true }.flowIn(2)
                        }
                        if let paid = p.purchasePrice, paid > 0 { ownershipCard(p, paid: paid).flowIn(3) }
                        detailsCard(p).flowIn(4)
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Delete \(p.kind == "home" ? "Home" : "Item")").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).tint(.red).controlSize(.large).padding(.top, 4)
                    } else if error == nil { ProgressView().padding(.top, 60) }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .refreshable { await load() }
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $setting) { if let p { SetValueSheet(property: p) { self.p = $0; changed() } } }
        .sheet(isPresented: $editing) { if let p { PropertyFormSheet(editing: p) { self.p = $0; changed() } } }
        .sheet(isPresented: $mortgage) {
            if let p {
                MortgageFormSheet(home: p.home, loans: loans, paidOffNow: p.home?.paidOff ?? false) { input in
                    do {
                        let r: PropertyResponse = try await auth.withFreshToken(.setMortgage(accountId: p.accountId, input))
                        self.p = r.property; changed(); return nil
                    } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
                }
            }
        }
        .confirmationDialog("Delete \(p?.name ?? "this")?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await remove() } }
        } message: { Text(p?.home?.mortgage == true && p?.home?.mode == "manual" ? "Its mortgage is removed too. This can't be undone." : "It's removed from your net worth. This can't be undone.") }
    }

    private func valueCard(_ p: Property) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    IconBadge(symbol: Self.symbol(p.kind), color: p.kind == "home" ? .green : .orange, size: 34)
                    Text(p.name).font(.title3.bold()).lineLimit(2)
                }
                Text(money(p.value)).font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText()).sensitive()
                Label(status(p), systemImage: p.kind == "home" && p.autoValue ? "chart.line.uptrend.xyaxis" : "pin.fill")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { setting = true } label: {
                    Label("Update value", systemImage: "square.and.pencil").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(.orange).padding(.top, 4)
            }
        }
    }

    private func status(_ p: Property) -> String {
        let set = p.valuedAt.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
        guard p.kind == "home" else { return "Set by you \(set)" }
        guard p.autoValue else { return "Set by you \(set) · automatic updates off" }
        guard let ix = p.index else { return "No home price data for this ZIP yet, so it stays at your value" }
        let ch = ix.change == 0 ? "" : " · \(ix.change > 0 ? "up" : "down") \(String(format: "%.1f", abs(ix.change) * 100))% since \(p.valueSource == "manual" ? "you set it" : "you bought it")"
        return "Follows home prices in ZIP \(String((p.details.zip ?? "").prefix(3)))xx (FHFA \(ix.latest))\(ch)"
    }

    private func autoCard(_ p: Property) -> some View {
        Card {
            Toggle(isOn: Binding(get: { p.autoValue }, set: { on in Task { await setAuto(on) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow home prices in your area").font(.subheadline.weight(.semibold))
                    Text(p.autoValue ? "Moves with the government's home price index for your ZIP area, updated every quarter."
                         : "Off: your own value stays until you turn this on.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(.green)
        }
    }

    private func ownershipCard(_ p: Property, paid: Double) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Since you bought it").font(.headline)
                HStack { Text("You paid"); Spacer(); Text(money(paid)).monospacedDigit().sensitive() }.font(.subheadline)
                let d = p.value - paid
                HStack { Text(d >= 0 ? "Gained" : "Lost"); Spacer(); Text(signedMoney(d)).monospacedDigit().foregroundStyle(d >= 0 ? Color.up : Color.down).sensitive() }.font(.subheadline)
                if let when = p.purchaseDate, let date = parseDay(when) {
                    Text("Bought \(date.formatted(.dateTime.month(.wide).year()))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func detailsCard(_ p: Property) -> some View {
        let d = p.details
        let rows: [(String, String?)] = p.kind == "home"
            ? [("Type", d.type?.capitalized), ("ZIP", d.zip), ("City", d.city), ("Bedrooms", d.beds.map { num($0) }), ("Bathrooms", d.baths.map { num($0) }),
               ("Square feet", d.sqft.map { $0.formatted() }), ("Lot", d.lot), ("Year built", d.yearBuilt.map(String.init)), ("Condition", d.condition?.capitalized),
               ("HOA", d.hoa.map { money($0) + "/mo" }), ("Updates", d.updates)]
            : [("Brand", d.brand), ("Model", d.model), ("Year", d.year.map(String.init)), ("Notes", d.notes)]
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Details").font(.headline); Spacer(); Button("Edit") { editing = true }.font(.subheadline.weight(.semibold)) }
                ForEach(rows.filter { !($0.1 ?? "").isEmpty }, id: \.0) { k, v in
                    HStack(alignment: .top) { Text(k).foregroundStyle(.secondary); Spacer(minLength: 20); Text(v ?? "").multilineTextAlignment(.trailing) }.font(.subheadline)
                }
            }
        }
    }

    private func num(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...1))) }
    static func symbol(_ kind: String) -> String { kind == "home" ? "house.fill" : kind == "watch" ? "clock.fill" : "shippingbox.fill" }

    private func load() async {
        error = nil
        do {
            let r: PropertyResponse = try await auth.withFreshToken(.property(accountId: accountId))
            withAnimation(Motion.spring) { p = r.property }
            if r.property.kind == "home", let all: AccountsResponse = try? await auth.withFreshToken(.accounts) {
                let own = r.property.home?.mode == "manual" ? r.property.home?.accountId : nil
                loans = all.accounts.filter { $0.type == .loan && $0.id != own }.map { LoanChoice(id: $0.id, name: $0.name, balance: NSDecimalNumber(decimal: $0.currentBalance).doubleValue) }
            }
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func setAuto(_ on: Bool) async {
        do {
            let r: PropertyResponse = try await auth.withFreshToken(.updateProperty(accountId: accountId, auto: on))
            withAnimation(Motion.spring) { p = r.property }; changed()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func changed() {
        NotificationCenter.default.post(name: .accountsChanged, object: nil)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func remove() async {
        do {
            let _: AnyDecodable = try await auth.withFreshToken(.deleteAccount(id: accountId))
            NotificationCenter.default.post(name: .accountRemoved, object: nil, userInfo: ["id": accountId])
            NotificationCenter.default.post(name: .accountsChanged, object: nil)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}

/// Type your own value. For a home, "Keep this value" turns off following area prices.
struct SetValueSheet: View {
    let property: Property
    var onSaved: (Property) -> Void
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var keep = true
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool
    private var amount: Double? { Double(value.filter { $0.isNumber || $0 == "." }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(money(property.value), text: $value).keyboardType(.decimalPad).focused($focused)
                    if property.kind == "home" { Toggle("Keep this value", isOn: $keep).tint(.green) }
                } header: { Text("What it's worth today") } footer: {
                    Text(property.kind != "home" ? "Folio keeps this until you change it."
                         : keep ? "Stops following area home prices until you turn that back on." : "Area home prices keep moving it from this number.")
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle("Update value").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }.disabled((amount ?? 0) <= 0 || saving)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard let amount else { return }
        saving = true; error = nil
        do {
            let r: PropertyResponse = try await auth.withFreshToken(.updateProperty(accountId: property.accountId, value: amount, auto: property.kind == "home" ? !keep : nil))
            onSaved(r.property); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }
}

/// Add a home, watch or other item, or edit one's details.
struct PropertyFormSheet: View {
    var editing: Property?
    var startKind = "home"
    var onSaved: (Property) -> Void
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "home"
    @State private var name = ""
    @State private var d = Property.Details()
    @State private var valueText = ""
    @State private var paidText = ""
    @State private var knowsPurchase = false
    @State private var bought = Calendar.current.date(byAdding: .year, value: -3, to: Date()) ?? Date()
    @State private var saving = false
    @State private var error: String?

    private static let types = ["house", "condo", "townhouse", "duplex / multi-family", "cabin", "land"]
    private static let conditions = ["excellent", "good", "fair", "needs work"]
    private func number(_ s: String) -> Double? { Double(s.filter { $0.isNumber || $0 == "." }) }
    private var isHome: Bool { kind == "home" }
    private var canSave: Bool {
        guard !saving else { return false }
        if editing != nil { return true }
        if isHome && (d.zip ?? "").count != 5 { return false }
        return (number(valueText) ?? 0) > 0 || (isHome && knowsPurchase && (number(paidText) ?? 0) > 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                if editing == nil {
                    Section {
                        Picker("", selection: $kind.animation(.snappy)) { Text("Home").tag("home"); Text("Watch").tag("watch"); Text("Other item").tag("item") }
                            .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    TextField(isHome ? "Nickname (e.g. Lake house)" : "Name (optional)", text: $name)
                    if isHome { homeFields } else { itemFields }
                } header: { Text(isHome ? "The home" : kind == "watch" ? "The watch" : "The item") }
                if editing == nil { valueSection }
                else { purchaseSection }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle(editing == nil ? "Add \(isHome ? "a Home" : kind == "watch" ? "a Watch" : "an Item")" : "Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }.disabled(!canSave)
                }
            }
            .onAppear(perform: fill)
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var homeFields: some View {
        Picker("Type", selection: Binding(get: { d.type ?? "house" }, set: { d.type = $0 })) { ForEach(Self.types, id: \.self) { Text($0.capitalized).tag($0) } }
        text("ZIP code", \.zip, hint: "Required", keyboard: .numberPad)
        text("City, state", \.city)
        dbl("Bedrooms", \.beds); dbl("Bathrooms", \.baths, hint: "e.g. 2.5")
        int("Finished sq ft", \.sqft); int("Year built", \.yearBuilt)
        text("Lot size", \.lot, hint: "e.g. 0.25 acre")
        Picker("Condition", selection: Binding(get: { d.condition ?? "good" }, set: { d.condition = $0 })) { ForEach(Self.conditions, id: \.self) { Text($0.capitalized).tag($0) } }
        dbl("HOA $/month", \.hoa, hint: "0 if none")
        text("Updates", \.updates, hint: "New roof 2023, remodeled kitchen…")
    }

    @ViewBuilder private var itemFields: some View {
        text("Brand", \.brand); text("Model", \.model); int("Year", \.year)
        text("Notes", \.notes, hint: "Condition, box & papers…")
    }

    private var valueSection: some View {
        Section {
            HStack { Text(isHome ? "Value today" : "What it's worth"); Spacer(); TextField(isHome && knowsPurchase ? "Optional" : "$0", text: $valueText).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            Toggle("I know what I paid", isOn: $knowsPurchase.animation(.snappy)).tint(.green)
            if knowsPurchase {
                HStack { Text("What I paid"); Spacer(); TextField("$0", text: $paidText).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                DatePicker("When", selection: $bought, in: ...Date(), displayedComponents: .date)
            }
        } header: { Text("Value") } footer: {
            Text(isHome ? "Leave today's value blank and Folio starts from what you paid, moved by home prices in your ZIP area since then. After that it follows area prices every quarter, and you can set your own value any time."
                 : "Folio keeps the value you give it. Change it any time.")
        }
    }

    private var purchaseSection: some View {
        Section {
            HStack { Text("What I paid"); Spacer(); TextField("Optional", text: $paidText).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            Toggle("Add the date", isOn: $knowsPurchase.animation(.snappy)).tint(.green)
            if knowsPurchase { DatePicker("When", selection: $bought, in: ...Date(), displayedComponents: .date) }
        } header: { Text("Purchase") }
    }

    private func text(_ label: String, _ key: WritableKeyPath<Property.Details, String?>, hint: String = "", keyboard: UIKeyboardType = .default) -> some View {
        HStack {
            Text(label); Spacer(minLength: 12)
            TextField(hint.isEmpty ? "Optional" : hint, text: Binding(get: { d[keyPath: key] ?? "" }, set: { d[keyPath: key] = $0.isEmpty ? nil : $0 }))
                .keyboardType(keyboard).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
        }
    }
    private func dbl(_ label: String, _ key: WritableKeyPath<Property.Details, Double?>, hint: String = "") -> some View {
        HStack {
            Text(label); Spacer(minLength: 12)
            TextField(hint.isEmpty ? "Optional" : hint, text: Binding(get: { d[keyPath: key].map { $0.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) } ?? "" },
                                                                    set: { d[keyPath: key] = Double($0.filter { $0.isNumber || $0 == "." }) }))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
        }
    }
    private func int(_ label: String, _ key: WritableKeyPath<Property.Details, Int?>) -> some View {
        HStack {
            Text(label); Spacer(minLength: 12)
            TextField("Optional", text: Binding(get: { d[keyPath: key].map(String.init) ?? "" }, set: { d[keyPath: key] = Int($0.filter(\.isNumber)) }))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
        }
    }

    private func fill() {
        guard let p = editing else { kind = startKind; return }
        kind = p.kind; name = p.name; d = p.details
        if let pp = p.purchasePrice { paidText = String(format: "%.0f", pp) }
        if let pd = p.purchaseDate, let date = parseDay(pd) { bought = date; knowsPurchase = true }
    }

    private func save() async {
        saving = true; error = nil
        if isHome && d.type == nil { d.type = "house" }
        if isHome && d.condition == nil { d.condition = "good" }
        let paid = number(paidText), when = knowsPurchase ? dayString(bought) : nil
        do {
            let r: PropertyResponse
            if let p = editing {
                r = try await auth.withFreshToken(.updateProperty(accountId: p.accountId, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name.trimmingCharacters(in: .whitespaces),
                                                                  details: d, purchasePrice: paid, purchaseDate: when))
            } else {
                r = try await auth.withFreshToken(.createProperty(kind: kind, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name.trimmingCharacters(in: .whitespaces),
                                                                  details: isHome ? d : Property.Details(brand: d.brand, model: d.model, year: d.year, notes: d.notes),
                                                                  value: number(valueText).flatMap { $0 > 0 ? $0 : nil }, purchasePrice: knowsPurchase ? paid : nil, purchaseDate: when))
            }
            NotificationCenter.default.post(name: .accountsChanged, object: nil)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved(r.property); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }
}

#endif

#if !PERSONAL
/// "Edit" on a home, watch or item from the Accounts list: loads it, then shows its details form.
struct PropertyEditLoader: View {
    let account: Account
    var onSaved: () -> Void
    @EnvironmentObject private var auth: AuthManager
    @State private var p: Property?
    @State private var failed = false
    var body: some View {
        Group {
            if let p { PropertyFormSheet(editing: p) { _ in onSaved() } }
            else if failed { EditAccountSheet(account: account, onSaved: onSaved) }
            else { ProgressView().task {
                do { let r: PropertyResponse = try await auth.withFreshToken(.property(accountId: account.id)); p = r.property }
                catch { failed = true }
            } }
        }
    }
}
#endif
