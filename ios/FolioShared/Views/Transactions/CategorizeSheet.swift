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

/// One new purchase at a time. The purchase sits on top of a small stack: tap a category (or swipe right to take the
/// suggestion, left to skip) and the card flies off while the next one slides forward. Folio Desktop shows the Mac's guess first.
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
    @State private var dragX: CGFloat = 0
    @State private var flying = false
    @State private var picked: String?
    @State private var confirm: (id: Int, text: String)?
    @State private var confirmN = 0

    init(items: [Transaction], onDone: @escaping () -> Void) {
        self.items = items
        self.onDone = onDone
        _queue = State(initialValue: items)
    }

    private var current: Transaction? { queue.first }
    private var total: Int { items.count }
    private var choices: [String] { Categories.choices.filter { $0 != "Income" && $0.lowercased() != "uncategorized" } }
    private func suggestion(for t: Transaction) -> String? {
        guard let s = t.suggestedCategory, choices.contains(s) else { return nil }
        return s
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Wash(tone: .spending)
                if let t = current {
                    VStack(spacing: 14) {
                        progress
                        cardStack
                        suggestionRow(for: t)
                        categoryGrid(for: t)
                    }
                    .padding(.horizontal, 16)
                    .transition(.opacity)
                } else {
                    allSet.transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let t = current { similarBar(t).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .navigationTitle("Sort purchases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if current != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Skip") { advance(category: nil) }.disabled(flying) }
                }
            }
            .animation(.smooth(duration: 0.35), value: current == nil)
            .sensoryFeedback(.selection, trigger: tick)
            .sensoryFeedback(.success, trigger: current == nil)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { if changed { onDone() } }
    }

    // MARK: Pieces

    private var progress: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(min(doneCount + 1, total)) of \(total)")
                    .font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                Spacer()
                Text("need a category").font(.subheadline).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                Capsule().fill(Color.blue.opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.blue)
                            .frame(width: max(8, geo.size.width * Double(doneCount) / Double(max(total, 1))))
                    }
            }
            .frame(height: 6)
        }
        .padding(.horizontal, 4)
        .animation(.smooth(duration: 0.4), value: doneCount)
    }

    /// The purchase on top, with the next two peeking out behind it.
    private var cardStack: some View {
        ZStack(alignment: .top) {
            ForEach(Array(queue.prefix(3).enumerated()).reversed(), id: \.element.id) { idx, t in
                purchaseCard(t, top: idx == 0)
                    .scaleEffect(1 - 0.05 * CGFloat(idx), anchor: .top)
                    .offset(y: 11 * CGFloat(idx))
                    .opacity(idx == 2 ? 0.55 : 1)
                    .offset(x: idx == 0 ? dragX : 0)
                    .rotationEffect(.degrees(idx == 0 ? Double(dragX) / 28 : 0), anchor: .bottom)
                    .opacity(idx == 0 ? max(0.0, 1 - Double(abs(dragX)) / 700) : 1)
                    .zIndex(Double(3 - idx))
                    .transition(.identity)
                    .allowsHitTesting(idx == 0)
                    .gesture(idx == 0 ? swipe : nil)
            }
        }
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
    }

    private func purchaseCard(_ t: Transaction, top: Bool) -> some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    IconBadge(symbol: Categories.style("Uncategorized").symbol, color: Categories.style("Uncategorized").color, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.displayName).font(.headline).lineLimit(1)
                        Text([parseDay(t.date)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), t.accountName]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text(money(abs(t.doubleAmount), cents: true))
                    .font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit().sensitive()
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .shadow(color: .black.opacity(top ? 0.10 : 0.05), radius: top ? 16 : 8, y: top ? 8 : 3)
        .overlay(alignment: top ? .center : .topLeading) { if top { swipeHint(for: t) } }
    }

    /// While dragging: "Skip" on the left, the suggestion on the right.
    @ViewBuilder private func swipeHint(for t: Transaction) -> some View {
        if dragX < -36 {
            hintPill("Skip", symbol: "arrow.uturn.left", color: .gray).opacity(min(1, Double(-dragX - 36) / 60))
        } else if dragX > 36, let s = suggestion(for: t) {
            hintPill(s, symbol: "checkmark", color: .blue).opacity(min(1, Double(dragX - 36) / 60))
        }
    }

    private func hintPill(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8).background(color, in: Capsule())
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { v in if !flying { dragX = v.translation.width } }
            .onEnded { v in
                guard !flying, let t = current else { return }
                let dx = v.predictedEndTranslation.width
                if dx < -140 { advance(category: nil) }
                else if dx > 140, let s = suggestion(for: t) { picked = s; advance(category: s) }
                else { withAnimation(.smooth(duration: 0.3)) { dragX = 0 } }
            }
    }

    /// A fixed-height row so the grid below never jumps between purchases with and without a guess.
    @ViewBuilder private func suggestionRow(for t: Transaction) -> some View {
        Group {
            if let s = suggestion(for: t) {
                let style = Categories.style(s)
                Button { picked = s; advance(category: s) } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: style.symbol, color: style.color, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Suggested").font(.caption).foregroundStyle(.secondary)
                            Text(s).font(.headline).foregroundStyle(.primary)
                        }
                        Spacer()
                        Text("Accept").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 7).background(Color.blue, in: Capsule())
                    }
                    .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 60)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.blue.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(GentlePressStyle())
                .disabled(flying)
            } else {
                Text("No guess for this one. Pick a category.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 60)
            }
        }
        .id(t.id)
        .transition(.opacity)
    }

    private func categoryGrid(for t: Transaction) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(choices, id: \.self) { c in
                    let style = Categories.style(c)
                    let on = picked == c
                    Button { picked = c; advance(category: c) } label: {
                        VStack(spacing: 6) {
                            IconBadge(symbol: on ? "checkmark" : style.symbol, color: style.color, size: 32)
                            Text(c).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(on ? style.color.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .scaleEffect(on ? 1.14 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: on)
                    }
                    .buttonStyle(GentlePressStyle())
                    .disabled(flying)
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) {
            if let confirm {
                Label(confirm.text, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Color.up, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.bottom, 14)
                    .id(confirm.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.6).combined(with: .move(edge: .bottom)).combined(with: .opacity),
                                            removal: .opacity.combined(with: .move(edge: .top))))
            }
        }
        .overlay(alignment: .top) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Color.down).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func similarBar(_ t: Transaction) -> some View {
        let others = queue.dropFirst().filter { $0.merchantKey == t.merchantKey }.count
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("Now").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(t.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(money(abs(t.doubleAmount), cents: true)).font(.subheadline.weight(.bold)).monospacedDigit().sensitive()
            }
            .id(t.id)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            .clipped()
            Divider()
            Toggle(isOn: $applyToSimilar.animation(.smooth)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Every \(t.displayName)").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(applyToSimilar
                     ? "Past and future ones too\(others > 0 ? ", plus \(others) more here" : "")."
                     : "Only this purchase.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
        .background(alignment: .bottom) {
            // Hides the grid scrolling underneath, with a soft top edge.
            Rectangle().fill(.regularMaterial).ignoresSafeArea()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
    }

    private var allSet: some View {
        VStack(spacing: 10) {
            Image(systemName: sortedCount == 0 ? "clock.fill" : "checkmark.circle.fill").font(.system(size: 64))
                .foregroundStyle(sortedCount == 0 ? Color.secondary : Color.up)
                .symbolEffect(.bounce, value: queue.isEmpty)
            Text(sortedCount == 0 ? "Skipped for now" : "All sorted").font(.title.bold())
            Text(sortedCount == 0 ? "They'll stay on Spending until you sort them."
                 : sortedCount == 1 ? "1 purchase sorted. Your spending is up to date."
                 : "\(sortedCount) purchases sorted. Your spending is up to date.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { dismiss() } label: { Text("Done").font(.headline).frame(maxWidth: .infinity).frame(height: 30) }
                .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 14)
        }
        .padding(.horizontal, 32)
    }

    // MARK: Actions

    /// Sends the top card off (right when it's sorted, left when skipped), then brings the next one forward.
    /// `category == nil` means skip.
    private func advance(category: String?) {
        guard !flying, let t = current else { return }
        flying = true
        tick += 1
        error = nil
        let similar = applyToSimilar
        // Same-merchant purchases waiting here get the category too when it applies to all of them.
        let covered = category != nil && similar ? queue.filter { $0.merchantKey == t.merchantKey } : [t]
        let dir: CGFloat = category == nil ? -1 : 1

        if let category {
            changed = true
            Task {
                do {
                    let _: AnyDecodable = try await auth.withFreshToken(.updateTransaction(
                        id: t.id, userName: nil, note: nil, category: category, applyToSimilar: similar))
                } catch {
                    // Put it back so nothing is silently lost.
                    withAnimation(.smooth) {
                        queue.insert(contentsOf: covered, at: 0)
                        doneCount = max(0, doneCount - covered.count)
                        sortedCount = max(0, sortedCount - covered.count)
                        self.error = "Couldn't save \(t.displayName): " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    }
                }
            }
        }

        if let category {
            confirmN += 1
            let id = confirmN
            let n = covered.count
            withAnimation(.spring(response: 0.38, dampingFraction: 0.65)) {
                confirm = (id, n > 1 ? "\(n) purchases → \(category)" : "\(t.displayName) → \(category)")
            }
            Task {
                try? await Task.sleep(for: .milliseconds(1700))
                if confirm?.id == id { withAnimation(.smooth(duration: 0.3)) { confirm = nil } }
            }
        }

        withAnimation(.easeIn(duration: 0.3).delay(category == nil ? 0 : 0.12)) {
            dragX = dir * 560
        } completion: {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) {
                dragX = 0
                queue.removeAll { q in covered.contains { $0.id == q.id } }
                doneCount += covered.count
                if category != nil { sortedCount += covered.count }
            }
            picked = nil
            flying = false
        }
    }
}
