import SwiftUI

extension Transaction {
    /// A purchase nobody has put in a category yet (Folio: no category at all; Folio Desktop: the Mac's "Uncategorized").
    var needsCategory: Bool {
        guard isDebit, !isOthersShare else { return false }
        guard let c = categoryName?.trimmingCharacters(in: .whitespaces), !c.isEmpty else { return true }
        return c.lowercased() == "uncategorized"
    }
}

/// Decides when Spending asks you to sort new purchases: once per launch, and again only when new ones show up.
@MainActor
enum CategorizePrompt {
    /// Purchases already shown in the prompt since the app opened, so "Later" really means later.
    private static var asked = Set<String>()

    /// The uncategorized purchases from the last 60 days that haven't been asked about since launch, newest first.
    static func due(in rows: [Transaction]) -> [Transaction] {
        rows.filter { $0.needsCategory && !asked.contains($0.id) }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    static func markAsked(_ rows: [Transaction]) { asked.formUnion(rows.map(\.id)) }
}

/// One new purchase at a time: tap its category and the next one slides in. Folio Desktop shows the Mac's guess first.
struct CategorizeSheet: View {
    let items: [Transaction]
    var onDone: () -> Void

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss

    @State private var queue: [Transaction]
    @State private var doneCount = 0
    @State private var sortedCount = 0
    @State private var applyToSimilar = true
    @State private var error: String?
    @State private var changed = false
    @State private var tick = 0

    init(items: [Transaction], onDone: @escaping () -> Void) {
        self.items = items
        self.onDone = onDone
        _queue = State(initialValue: items)
    }

    private var current: Transaction? { queue.first }
    private var total: Int { items.count }
    private var choices: [String] { Categories.choices.filter { $0 != "Income" && $0.lowercased() != "uncategorized" } }

    var body: some View {
        NavigationStack {
            ZStack {
                Wash(tone: .spending)
                ScrollView {
                    VStack(spacing: 14) {
                        if let t = current {
                            progress
                            purchaseCard(t)
                                .id(t.id)
                                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                        removal: .move(edge: .leading).combined(with: .opacity)))
                            similarToggle(t)
                            if let s = t.suggestedCategory, choices.contains(s) { suggestion(s, for: t) }
                            categoryGrid(for: t)
                            if let error {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundStyle(Color.down)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
                            }
                            Button { skip() } label: {
                                Text("Skip this one").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                            }
                            .foregroundStyle(.secondary)
                        } else {
                            allSet.transition(.scale(scale: 0.9).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                    .animation(.smooth(duration: 0.35), value: queue.first?.id)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("New transactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if current != nil { Button("Later") { close() } }
                }
            }
            .sensoryFeedback(.selection, trigger: tick)
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(false)
        .onDisappear { if changed { onDone() } }
    }

    // MARK: Pieces

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(total == 1 ? "1 purchase needs a category" : "\(total) purchases need a category")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ProgressBar(fraction: Double(doneCount) / Double(max(total, 1)), color: .blue)
        }
        .padding(.horizontal, 4)
    }

    private func purchaseCard(_ t: Transaction) -> some View {
        Card {
            HStack(spacing: 14) {
                IconBadge(symbol: Categories.style("Uncategorized").symbol, color: Categories.style("Uncategorized").color, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.displayName).font(.title3.bold()).lineLimit(2)
                    Text([parseDay(t.date)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), t.accountName]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(money(abs(t.doubleAmount), cents: true))
                    .font(.title3.bold()).monospacedDigit().sensitive()
            }
        }
    }

    private func suggestion(_ s: String, for t: Transaction) -> some View {
        let style = Categories.style(s)
        return Button { assign(s, to: t) } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: style.symbol, color: style.color, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Suggested").font(.caption).foregroundStyle(.secondary)
                    Text(s).font(.headline).foregroundStyle(.primary)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.blue)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.blue.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(GentlePressStyle())
    }

    private func categoryGrid(for t: Transaction) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(choices, id: \.self) { c in
                let style = Categories.style(c)
                Button { assign(c, to: t) } label: {
                    VStack(spacing: 6) {
                        IconBadge(symbol: style.symbol, color: style.color, size: 34)
                        Text(c).font(.caption.weight(.medium)).foregroundStyle(.primary)
                            .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                            .frame(height: 30, alignment: .top)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(GentlePressStyle())
            }
        }
    }

    private func similarToggle(_ t: Transaction) -> some View {
        let others = queue.dropFirst().filter { $0.merchantKey == t.merchantKey }.count
        return Card {
            Toggle(isOn: $applyToSimilar.animation(.smooth)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Every \(t.displayName) purchase").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(applyToSimilar
                         ? "Past and future ones go there too\(others > 0 ? ", including \(others) more here" : "")."
                         : "Only this purchase.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var allSet: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Color.up)
                    .symbolEffect(.bounce, value: queue.isEmpty)
                Text(sortedCount == 0 ? "Skipped for now" : "All sorted").font(.title2.bold())
                Text(sortedCount == 0 ? "They'll stay on Spending until you sort them." : "Your spending is up to date.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { close() } label: { Text("Done").font(.headline).frame(maxWidth: .infinity).frame(height: 30) }
                    .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .padding(.top, 40)
    }

    // MARK: Actions

    private func assign(_ category: String, to t: Transaction) {
        tick += 1
        error = nil
        let similar = applyToSimilar
        // Same-merchant purchases waiting here get the category too when it applies to all of them.
        let covered = similar ? queue.filter { $0.merchantKey == t.merchantKey } : [t]
        withAnimation(.smooth(duration: 0.35)) {
            queue.removeAll { q in covered.contains { $0.id == q.id } }
            doneCount += covered.count
            sortedCount += covered.count
        }
        changed = true
        Task {
            do {
                let _: AnyDecodable = try await auth.withFreshToken(.updateTransaction(
                    id: t.id, userName: nil, note: nil, category: category, applyToSimilar: similar))
                if queue.isEmpty { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            } catch {
                // Put it back so nothing is silently lost.
                withAnimation(.smooth) {
                    queue.insert(contentsOf: covered, at: 0)
                    doneCount -= covered.count
                    sortedCount -= covered.count
                    self.error = "Couldn't save \(t.displayName): " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                }
            }
        }
    }

    private func skip() {
        tick += 1
        withAnimation(.smooth(duration: 0.35)) {
            if !queue.isEmpty { queue.removeFirst() }
            doneCount += 1
        }
    }

    private func close() {
        dismiss()
    }
}
