import SwiftUI

/// Every bill and subscription Folio found in your transactions, what's due next, and what it all adds up to.
struct BillsView: View {
    @EnvironmentObject private var auth: AuthManager
    @State private var data: Recurring?
    @State private var loaded = false
    @State private var error: String?
    @AppStorage("hiddenBills") private var hiddenRaw = ""
    #if PERSONAL
    @State private var adding = false
    #endif

    private var hidden: Set<String> { Set(hiddenRaw.split(separator: "|").map(String.init)) }
    private func hide(_ id: String) { withAnimation(Motion.spring) { hiddenRaw = (hidden.union([id])).sorted().joined(separator: "|") }; remind() }
    private func unhideAll() { withAnimation(Motion.spring) { hiddenRaw = "" }; remind() }
    private func remind() { Task { await BillReminders.shared.refresh(auth) } }

    private var items: [RecurringItem] { (data?.items ?? []).filter { !hidden.contains($0.id) } }
    private var subs: [RecurringItem] { items.filter(\.isSubscription) }
    private var bills: [RecurringItem] { items.filter { !$0.isSubscription } }
    private var upcoming: [UpcomingBill] { (data?.upcoming ?? []).filter { !hidden.contains($0.id) } }
    private var monthly: Double { items.reduce(0) { $0 + $1.monthly } }
    private var subsMonthly: Double { subs.reduce(0) { $0 + $1.monthly } }

    var body: some View {
        ZStack {
            Wash(tone: .plan)
            ScrollView {
                VStack(spacing: 14) {
                    if let error { ErrorBanner(message: error) { Task { await load() } } }
                    if loaded { Card { VStack(spacing: 10) { BillReminderControls() } }.flowIn(0) }
                    #if !PERSONAL
                    if loaded { ScheduleLinkCard().flowIn(0) }
                    #endif
                    if loaded && items.isEmpty && upcoming.isEmpty {
                        EmptyStateCard(
                            symbol: "calendar.badge.clock",
                            title: "No bills found yet",
                            message: "Folio looks for charges that repeat. Once an account has a few months of history, your bills and subscriptions show up here on their own."
                        )
                    } else if data != nil {
                        totalCard.flowIn(0)
                        if !upcoming.isEmpty { upcomingCard.flowIn(1) }
                        if !subs.isEmpty { listCard("Subscriptions", subtitle: "\(money(subsMonthly)) a month", rows: subs, canCancel: true).flowIn(2) }
                        if !bills.isEmpty { listCard("Bills", subtitle: "\(money(bills.reduce(0) { $0 + $1.monthly })) a month", rows: bills, canCancel: false).flowIn(3) }
                        footer
                    } else {
                        ForEach(0..<2, id: \.self) { _ in Card { Color.clear.frame(height: 130) }.redacted(reason: .placeholder).shimmer() }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .folioRefresh { await load() }
        }
        .navigationTitle("Bills & subscriptions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        #if PERSONAL
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add a repeating charge") } }
        .sheet(isPresented: $adding) { AddRepeatingChargeSheet { await load(); remind() }.environmentObject(auth) }
        #endif
    }

    // MARK: Cards

    private var totalCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                #if PERSONAL
                Text("Subscriptions & bills").font(.subheadline).foregroundStyle(.secondary)
                #else
                Text("Repeating charges").font(.subheadline).foregroundStyle(.secondary)
                #endif
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    CountingText(money(monthly)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit().sensitive()
                    Text("a month").font(.title3).foregroundStyle(.secondary)
                }
                HStack(spacing: 16) {
                    stat(money(monthly * 12), "a year")
                    if !subs.isEmpty { stat(money(subsMonthly * 12), "on \(subs.count) subscription\(subs.count == 1 ? "" : "s") a year") }
                }
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            CountingText(value).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var upcomingCard: some View {
        let due = upcoming.reduce(0) { $0 + $1.amount }
        #if PERSONAL
        // Folio Desktop: split what's coming out by kind, so the pieces add up to the total
        let groups: [(label: String, kind: String)] = [("Subscriptions", "subscription"), ("Bills", "bill"), ("Credit card payments", "card"), ("Transfers to savings", "transfer")]
        let parts = groups.map { g in (g.label, upcoming.filter { ($0.kind ?? "bill") == g.kind }) }.filter { !$0.1.isEmpty }
        if upcoming.contains(where: { $0.kind != nil }) {
            return AnyView(VStack(spacing: 14) {
                SectionTitle("Coming up", trailing: "\(money(due, cents: true)) in 30 days")
                ForEach(parts, id: \.0) { label, list in
                    VStack(spacing: 6) {
                        HStack {
                            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            CountingText(money(list.reduce(0) { $0 + $1.amount }, cents: true)).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
                        }
                        .padding(.horizontal, 4)
                        upcomingRows(list)
                    }
                }
                HStack {
                    Text("Total").font(.subheadline.weight(.bold))
                    Spacer()
                    CountingText(money(due, cents: true)).font(.subheadline.weight(.bold)).monospacedDigit().sensitive()
                }
                .padding(.horizontal, 4)
            })
        }
        #endif
        return AnyView(VStack(spacing: 8) {
            SectionTitle("Coming up", trailing: "\(money(due)) in 30 days")
            upcomingRows(upcoming)
        })
    }

    private func upcomingRows(_ list: [UpcomingBill]) -> some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.uid) { i, u in
                    if i > 0 { Divider().padding(.leading, 70) }
                    HStack(spacing: 12) {
                        DateChip(date: u.date)
                        Text(u.name).font(.body).lineLimit(1)
                        Spacer(minLength: 8)
                        CountingText((u.estimated ? "~" : "") + money(u.amount, cents: true)).font(.body.weight(.medium)).monospacedDigit().sensitive()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
        }
    }

    private func listCard(_ title: String, subtitle: String, rows: [RecurringItem], canCancel: Bool) -> some View {
        VStack(spacing: 8) {
            SectionTitle(title, trailing: subtitle)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Divider().padding(.leading, 16) }
                        row(r, canCancel: canCancel)
                    }
                }
            }
        }
    }

    private func row(_ r: RecurringItem, canCancel: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(r.name).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                CountingText((r.estimated ? "~" : "") + money(r.amount, cents: true)).font(.body.weight(.semibold)).monospacedDigit().sensitive()
            }
            HStack {
                Text("\(r.frequencyLabel) · next \(shortDay(r.nextDate))").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if r.frequency != "monthly" { CountingText("\(money(r.monthly, cents: true)) a month").font(.caption).foregroundStyle(.secondary).sensitive() }
            }
            if let p = r.priceChange, p.to > p.from {
                Label("Price went up \(money(p.to - p.from, cents: true)), from \(money(p.from, cents: true))", systemImage: "arrow.up.right.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            if canCancel, let url = cancelURL(r.name) { Link(destination: url) { Label("How to cancel \(r.name)", systemImage: "questionmark.circle") } }
            #if PERSONAL
            if r.manual == true { Button(role: .destructive) { remove(r.id) } label: { Label("Remove this charge", systemImage: "trash") } }
            #endif
            Button(role: .destructive) { hide(r.id) } label: { Label("This isn't a bill", systemImage: "eye.slash") }
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Text("Found automatically from your transactions, so it can miss a charge or guess an amount (marked with ~). Press and hold a row for options. Folio never contacts a company or cancels anything for you, and never takes a cut of what you save.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !hidden.isEmpty { Button("Show \(hidden.count) hidden", action: unhideAll).font(.footnote.weight(.semibold)) }
        }
        .padding(.horizontal, 12).padding(.top, 4)
    }

    // MARK: Helpers

    #if PERSONAL
    private func remove(_ id: String) {
        Task {
            let _: AnyDecodable? = try? await auth.withFreshToken(.removeRecurring(id: id))
            await load()
            remind()
        }
    }
    #endif

    private func shortDay(_ s: String) -> String { (parseDay(s) ?? Date()).formatted(.dateTime.month(.abbreviated).day()) }

    private func cancelURL(_ name: String) -> URL? {
        let q = "how to cancel \(name)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://www.google.com/search?q=\(q)")
    }

    private func load() async {
        error = nil
        do {
            data = try await auth.withFreshToken(.recurring)
        } catch {
            if data == nil { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
        loaded = true
    }
}

/// "NOV / 12" date block used in lists of what's coming up.
struct DateChip: View {
    let date: String
    var body: some View {
        let d = parseDay(date) ?? Date()
        VStack(spacing: 0) {
            Text(d.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.red)
            Text(d.formatted(.dateTime.day())).font(.system(size: 17, weight: .semibold, design: .rounded))
        }
        .frame(width: 42, height: 42)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#if PERSONAL
/// Add a repeating charge by hand (Folio Desktop): the Mac keeps it, so it shows on both.
struct AddRepeatingChargeSheet: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    var onSaved: () async -> Void
    @State private var name = ""
    @State private var amountText = ""
    @State private var frequency = "monthly"
    @State private var next = Date()
    @State private var subscription = true
    @State private var saving = false

    private var amount: Double? { Double(amountText.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")) }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && (amount ?? 0) > 0 && !saving }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (like Amazon Prime)", text: $name)
                    TextField("Amount", text: $amountText).keyboardType(.decimalPad)
                }
                Section {
                    Picker("Repeats", selection: $frequency) {
                        Text("Monthly").tag("monthly"); Text("Every 2 weeks").tag("biweekly"); Text("Weekly").tag("weekly"); Text("Yearly").tag("yearly")
                    }
                    DatePicker("Next charge", selection: $next, displayedComponents: .date)
                    Picker("Kind", selection: $subscription) { Text("Subscription").tag(true); Text("Bill").tag(false) }.pickerStyle(.segmented)
                }
                Section { Text("It repeats on its own from that date. Press and hold it in the list to remove it.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Add a repeating charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let amount, amount > 0 else { return }
        saving = true
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.locale = Locale(identifier: "en_US_POSIX")
        let day = df.string(from: next)
        let clean = name.trimmingCharacters(in: .whitespaces)
        Task {
            let _: AnyDecodable? = try? await auth.withFreshToken(.addRecurring(name: clean, amount: amount, frequency: frequency, next: day, subscription: subscription))
            await onSaved()
            dismiss()
        }
    }
}
#endif
