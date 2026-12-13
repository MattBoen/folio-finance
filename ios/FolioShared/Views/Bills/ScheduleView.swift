import SwiftUI

#if !PERSONAL

// MARK: - Model

struct Schedule: Decodable, Sendable {
    var today: String
    var accounts: [Outlook]
    var items: [Item]
    var choices: [Choice]

    struct Outlook: Decodable, Sendable, Identifiable {
        var id: String; var name: String; var balance: Double; var events: [Event]
        var due30: Double; var in30: Double; var lowest: Low?; var ok: Bool; var short: Double
    }
    struct Low: Decodable, Sendable { var date: String; var balance: Double }
    struct Event: Decodable, Sendable, Identifiable {
        var date: String; var name: String; var amount: Double; var income: Bool; var estimated: Bool; var itemId: String; var balance: Double
        var id: String { itemId + date }
    }
    struct Item: Decodable, Sendable, Identifiable, Hashable {
        var id: String; var source: String; var name: String; var amount: Double; var direction: String; var estimated: Bool; var when: String
        var accountId: String?; var account: String?; var toAccountId: String?; var toAccount: String?; var hidden: Bool; var note: String?
        var day: Int?; var kind: String; var nextDate: String?
        var isCustom: Bool { source == "custom" }
        var customId: String? { isCustom ? String(id.dropFirst(2)) : nil }
    }
    struct Choice: Decodable, Sendable, Identifiable, Hashable { var id: String; var name: String; var type: String; var subtype: String? }
}

struct CreatedId: Decodable, Sendable { let id: String }

extension Endpoint {
    static var schedule: Endpoint { .get("/schedule") }
    struct SchedulePayment: Encodable {
        var name: String; var amount: Double; var direction: String; var kind: String; var day: Int
        var accountId: String?; var toAccountId: String?; var note: String?
        enum CodingKeys: String, CodingKey { case name, amount, direction, kind, day, accountId, toAccountId, note }
        /// Sends empty accounts as null so an edit can clear them.
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name); try c.encode(amount, forKey: .amount); try c.encode(direction, forKey: .direction)
            try c.encode(kind, forKey: .kind); try c.encode(day, forKey: .day)
            try c.encode(accountId, forKey: .accountId); try c.encode(toAccountId, forKey: .toAccountId); try c.encode(note, forKey: .note)
        }
    }
    static func addScheduled(_ p: SchedulePayment) -> Endpoint { .post("/schedule", body: p) }
    static func updateScheduled(id: String, _ p: SchedulePayment) -> Endpoint { .patch("/schedule/\(id)", body: p) }
    static func deleteScheduled(id: String) -> Endpoint { .delete("/schedule/\(id)") }
    static func hideScheduled(id: String, hidden: Bool) -> Endpoint {
        struct Body: Encodable { let id: String; let hidden: Bool }
        return .put("/schedule/hidden", body: Body(id: id, hidden: hidden))
    }
}

// MARK: - Screen

/// What's coming out of and into each checking account over the next six weeks, the balance after each, and the lowest point.
struct ScheduleView: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var data: Schedule?
    @State private var error: String?
    @State private var editing: Schedule.Item?
    @State private var adding = false
    @State private var showHidden = false

    var body: some View {
        ZStack {
            Wash(tone: .plan)
            ScrollView {
                VStack(spacing: 14) {
                    if let error { ErrorBanner(message: error) { Task { await load() } } }
                    if let d = data {
                        if d.accounts.isEmpty && d.items.isEmpty {
                            EmptyStateCard(symbol: "calendar.badge.clock", title: "Nothing scheduled yet",
                                           message: "Add rent, transfers to savings or your paycheck, and Folio shows whether checking covers what's coming. Bills it finds in your checking account show up here too.")
                        }
                        ForEach(Array(d.accounts.enumerated()), id: \.element.id) { i, a in outlookCard(a).flowIn(i) }
                        itemsCard(d.items.filter { !$0.hidden }, title: "Scheduled").flowIn(d.accounts.count)
                        let hidden = d.items.filter(\.hidden)
                        if !hidden.isEmpty {
                            Button { withAnimation(Motion.spring) { showHidden.toggle() } } label: {
                                Text(showHidden ? "Hide hidden payments" : "Show \(hidden.count) hidden").font(.footnote.weight(.semibold))
                            }
                            if showHidden { itemsCard(hidden, title: "Hidden") }
                        }
                        Text("Swipe one Folio found to hide it. Tap one of yours to change it.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                    } else if error == nil {
                        ForEach(0..<2, id: \.self) { _ in Card { Color.clear.frame(height: 130) }.redacted(reason: .placeholder).shimmer() }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .folioRefresh { await load() }
        }
        .navigationTitle("Scheduled payments").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus").accessibilityLabel("Add a payment") } } }
        .sheet(isPresented: $adding) { ScheduleEditor(item: nil, choices: data?.choices ?? []) { Task { await load() } } }
        .sheet(item: $editing) { ScheduleEditor(item: $0, choices: data?.choices ?? []) { Task { await load() } } }
        .task { await load() }
    }

    private func outlookCard(_ a: Schedule.Outlook) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(a.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text(money(a.balance)).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
                }
                HStack(spacing: 8) {
                    Image(systemName: a.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(a.ok ? Color.up : .orange)
                    Group {
                        if let low = a.lowest {
                            Text(a.ok ? "Covers the next 30 days. Lowest point is \(money(low.balance)) on \(dayHeader(low.date))."
                                 : "Runs \(money(a.short)) short on \(dayHeader(low.date)). Move money in before then.")
                        } else { Text("Nothing due in the next 30 days.") }
                    }
                    .font(.subheadline)
                }
                Divider()
                ForEach(a.events.prefix(12)) { e in
                    HStack(spacing: 12) {
                        DateChip(date: e.date)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name).font(.subheadline).lineLimit(1)
                            Text("Leaves \(money(e.balance))").font(.caption).foregroundStyle(e.balance < 0 ? Color.down : .secondary).sensitive()
                        }
                        Spacer(minLength: 8)
                        Text((e.income ? "+" : "−") + (e.estimated ? "~" : "") + money(e.amount, cents: true))
                            .font(.subheadline).monospacedDigit().foregroundStyle(e.income ? Color.up : .primary).sensitive()
                    }
                }
            }
        }
    }

    private func itemsCard(_ items: [Schedule.Item], title: String) -> some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack { Text(title).font(.headline); Spacer(); if title == "Scheduled" { Button("Add") { adding = true }.font(.subheadline.weight(.semibold)) } }.padding(16)
                if items.isEmpty { Text("Nothing here yet.").font(.subheadline).foregroundStyle(.secondary).padding([.horizontal, .bottom], 16) }
                List {
                    ForEach(items) { it in
                        row(it)
                            .contentShape(Rectangle())
                            .onTapGesture { if it.isCustom { editing = it } }
                            .accessibilityAddTraits(it.isCustom ? .isButton : [])
                            .swipeActions(edge: .trailing) {
                                if let id = it.customId {
                                    Button(role: .destructive) { Task { await remove(id) } } label: { Label("Delete", systemImage: "trash") }
                                } else {
                                    Button { Task { await hide(it) } } label: { Label(it.hidden ? "Show" : "Hide", systemImage: it.hidden ? "eye" : "eye.slash") }.tint(.orange)
                                }
                            }
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain).scrollDisabled(true).frame(height: CGFloat(items.count) * 62)
            }
        }
    }

    private func row(_ it: Schedule.Item) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: it.direction == "in" ? "arrow.down.circle.fill" : it.toAccount != nil ? "arrow.left.arrow.right" : "calendar", color: it.direction == "in" ? .green : .indigo, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(it.name).font(.subheadline).foregroundStyle(it.hidden ? .secondary : .primary).lineLimit(1)
                Text([it.when, it.toAccount.map { "to \($0)" }, it.isCustom ? nil : "found by Folio"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text((it.direction == "in" ? "+" : "") + (it.estimated ? "~" : "") + money(it.amount, cents: true)).font(.subheadline).monospacedDigit().sensitive()
            if it.isCustom { Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary) }
        }
        .frame(height: 50)
    }

    private func load() async {
        do { let d: Schedule = try await auth.withFreshToken(.schedule); withAnimation(Motion.spring) { data = d; error = nil } }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
    private func remove(_ id: String) async {
        do { let _: AnyDecodable = try await auth.withFreshToken(.deleteScheduled(id: id)); await load() }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
    private func hide(_ it: Schedule.Item) async {
        do { let _: AnyDecodable = try await auth.withFreshToken(.hideScheduled(id: it.id, hidden: !it.hidden)); await load() }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}

// MARK: - Editor

struct ScheduleEditor: View {
    var item: Schedule.Item?
    var choices: [Schedule.Choice]
    var onSaved: () -> Void
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var incoming = false
    @State private var varies = false
    @State private var lastDay = false
    @State private var day = 1
    @State private var from: String?
    @State private var to: String?
    @State private var note = ""
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDelete = false

    private var checking: [Schedule.Choice] { choices.filter { $0.type == "depository" && !(($0.subtype ?? "").lowercased().contains("sav")) } }
    private var amt: Double? { Double(amount.filter { $0.isNumber || $0 == "." }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("", selection: $incoming.animation(.snappy)) { Text("Money out").tag(false); Text("Money in").tag(true) }
                        .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    TextField(incoming ? "Name (e.g. Paycheck)" : "Name (e.g. Rent)", text: $name)
                    HStack { Text("Amount"); Spacer(); TextField("$0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit() }
                    Toggle("Amount varies", isOn: $varies).tint(.green)
                }
                Section("When") {
                    Toggle("Last day of the month", isOn: $lastDay.animation(.snappy)).tint(.green)
                    if !lastDay { Stepper("Day \(day) of the month", value: $day, in: 1...31) }
                }
                Section {
                    Picker(incoming ? "Lands in" : "Paid from", selection: $from) {
                        Text("None").tag(String?.none)
                        ForEach(checking) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    if !incoming {
                        Picker("Goes to", selection: $to) {
                            Text("None").tag(String?.none)
                            ForEach(choices.filter { $0.id != from }) { Text($0.name).tag(String?.some($0.id)) }
                        }
                    }
                } header: { Text("Accounts") } footer: { Text("Pick the checking account so it counts in what's coming up there.") }
                Section { TextField("Note (optional)", text: $note) }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
                if item != nil {
                    Section {
                        Button("Delete Payment", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .confirmationDialog("Delete this payment?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await remove() } }
            }
            .navigationTitle(item == nil ? "New Payment" : "Edit Payment").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save").bold() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (amt ?? 0) <= 0 || saving)
                }
            }
            .onAppear(perform: fill)
        }
    }

    private func fill() {
        guard let it = item else { from = checking.first?.id; return }
        name = it.name; amount = String(format: "%.2f", it.amount); incoming = it.direction == "in"; varies = it.kind == "variable"
        if let d = it.day { lastDay = d == 0; day = d == 0 ? 1 : d }
        from = it.accountId; to = it.toAccountId; note = it.note ?? ""
    }

    private func save() async {
        guard let amt else { return }
        saving = true; error = nil
        let p = Endpoint.SchedulePayment(name: name.trimmingCharacters(in: .whitespaces), amount: amt, direction: incoming ? "in" : "out", kind: varies ? "variable" : "fixed",
                                         day: lastDay ? 0 : day, accountId: from, toAccountId: incoming ? nil : to, note: note.isEmpty ? nil : note)
        do {
            if let id = item?.customId { let _: AnyDecodable = try await auth.withFreshToken(.updateScheduled(id: id, p)) }
            else { let _: CreatedId = try await auth.withFreshToken(.addScheduled(p)) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved(); dismiss()
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        saving = false
    }

    private func remove() async {
        guard let id = item?.customId else { return }
        do { let _: AnyDecodable = try await auth.withFreshToken(.deleteScheduled(id: id)); onSaved(); dismiss() }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}

/// The way in from Bills & subscriptions.
struct ScheduleLinkCard: View {
    var body: some View {
        NavigationLink { ScheduleView() } label: {
            Card {
                HStack(spacing: 12) {
                    IconBadge(symbol: "calendar.badge.clock", color: .indigo, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scheduled payments").font(.headline)
                        Text("Will checking cover what's coming? Add rent, transfers and paychecks.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

#endif
