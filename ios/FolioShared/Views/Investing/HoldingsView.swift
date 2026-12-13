import SwiftUI

/// The top positions across every investment account, with what each is worth and how it has done since you bought it.
struct HoldingsCard: View {
    let summary: HoldingsSummary
    let accounts: [Account]

    var body: some View {
        NavigationLink { HoldingsScreen(summary: summary, accounts: accounts) } label: {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("What you own").font(.headline)
                        Spacer()
                        Text("All \(summary.holdings.count)").font(.subheadline).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                    if let g = summary.gain, let p = summary.gainPercent {
                        HStack(spacing: 8) {
                            CountingText(signedMoney(g)).font(.title3.bold()).foregroundStyle(g >= 0 ? Color.up : Color.down).monospacedDigit().sensitive()
                            Text("(\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))%) since you bought").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(summary.holdings.prefix(5)) { HoldingRow(h: $0) }
                    if summary.holdings.count > 5 { Text("and \(summary.holdings.count - 5) more").font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct HoldingRow: View {
    let h: HoldingsSummary.Holding
    var body: some View {
        HStack(spacing: 12) {
            Text((h.ticker ?? "CASH").prefix(5))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .frame(width: 46, height: 30)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(h.name).font(.subheadline).lineLimit(1)
                Text(h.kind == "cash" ? "Cash" : "\(h.quantity.formatted(.number.precision(.fractionLength(0...2)))) shares · \(String(format: "%.0f", h.weight))%")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                CountingText(money(h.value)).font(.subheadline.weight(.semibold)).monospacedDigit().sensitive()
                if let p = h.ytdPercent {
                    Text("\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))% YTD").font(.caption.weight(.semibold)).foregroundStyle(p >= 0 ? Color.up : Color.down).monospacedDigit()
                } else if let p = h.gainPercent {
                    Text("\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))%").font(.caption.weight(.semibold)).foregroundStyle(p >= 0 ? Color.up : Color.down).monospacedDigit()
                }
            }
        }
    }
}

/// Every position, grouped by account, with a split by type at the top.
struct HoldingsScreen: View {
    let summary: HoldingsSummary
    let accounts: [Account]

    @State private var picked: HoldingsSummary.Holding?
    private var groups: [HoldingGroup] { HoldingGroup.make(summary.holdings, accounts: accounts) }

    var body: some View {
        ZStack {
            Wash(tone: .plan)
            ScrollView {
                VStack(spacing: 14) {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Total invested").font(.subheadline).foregroundStyle(.secondary)
                            CountingText(money(summary.total)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().sensitive()
                            if let g = summary.gain, let p = summary.gainPercent {
                                CountingText("\(signedMoney(g)) (\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))%) since you bought")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(g >= 0 ? Color.up : Color.down).monospacedDigit().sensitive()
                                if summary.coveredValue < summary.total * 0.95 {
                                    CountingText("Counts the \(money(summary.coveredValue)) where your broker reports what you paid.").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            if !summary.byKind.isEmpty {
                                GeometryReader { geo in
                                    HStack(spacing: 2) {
                                        ForEach(Array(summary.byKind.enumerated()), id: \.element.id) { i, k in
                                            Capsule().fill(kindColor(i)).frame(width: max(4, geo.size.width * k.percent / 100))
                                        }
                                    }
                                }.frame(height: 10)
                                ForEach(Array(summary.byKind.enumerated()), id: \.element.id) { i, k in
                                    HStack {
                                        Circle().fill(kindColor(i)).frame(width: 9, height: 9)
                                        Text(k.kind).font(.subheadline)
                                        Spacer()
                                        Text("\(String(format: "%.0f", k.percent))%").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                        CountingText(money(k.value)).font(.subheadline.weight(.medium)).monospacedDigit().frame(width: 88, alignment: .trailing).sensitive()
                                    }
                                }
                            }
                        }
                    }
                    ForEach(groups, id: \.name) { g in
                        VStack(spacing: 8) {
                            SectionTitle(g.name, trailing: money(g.total))
                            Card(padding: 0) {
                                VStack(spacing: 0) {
                                    ForEach(Array(g.rows.enumerated()), id: \.element.id) { i, r in
                                        if i > 0 { Divider().padding(.leading, 74) }
                                        TileButton(gentle: true) { picked = r } content: {
                                            HoldingRow(h: r).padding(.horizontal, 16).padding(.vertical, 11).contentShape(Rectangle())
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Text("Values and what you paid come from your broker through Plaid and can be a day behind. Some accounts don't share what you paid, so those positions show no gain. General information, not financial advice.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 12)
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("What you own")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picked) { HoldingDetailSheet(h: $0, accountName: HoldingGroup.name(for: $0.accountId, in: accounts)) }
    }

    private func kindColor(_ i: Int) -> Color { [Color.indigo, .teal, .orange, .pink, .gray][i % 5] }
}

// MARK: - Grouped by account

/// One investment account and everything it holds, biggest first.
struct HoldingGroup: Identifiable {
    let id: String
    let name: String
    let institution: String?
    let rows: [HoldingsSummary.Holding]
    let total: Double
    let gain: Double?
    /// The account's YTD: its holdings' YTDs weighted by what each was worth on Dec 31 (same as the Mac).
    let ytd: Double?
    let ytdPercent: Double?

    static func name(for id: String, in accounts: [Account]) -> String {
        accounts.first { $0.id == id }?.name ?? (id.hasPrefix("demo-") ? id.replacingOccurrences(of: "demo-", with: "").capitalized : "Account")
    }

    static func make(_ holdings: [HoldingsSummary.Holding], accounts: [Account]) -> [HoldingGroup] {
        Dictionary(grouping: holdings, by: \.accountId)
            .map { id, rows in
                let gains = rows.compactMap(\.gain)
                let priced = rows.filter { $0.ytdPercent != nil }
                let start = priced.reduce(0) { $0 + $1.value / (1 + $1.ytdPercent! / 100) }, now = priced.reduce(0) { $0 + $1.value }
                return HoldingGroup(id: id, name: name(for: id, in: accounts),
                                    institution: accounts.first { $0.id == id }?.institutionName,
                                    rows: rows.sorted { $0.value > $1.value },
                                    total: rows.reduce(0) { $0 + $1.value },
                                    gain: gains.isEmpty ? nil : gains.reduce(0, +),
                                    ytd: start > 0 ? now - start : nil,
                                    ytdPercent: start > 0 ? (now / start - 1) * 100 : nil)
            }
            .sorted { $0.total > $1.total }
    }
}

/// Every holding on the Investing tab, one card per account. Tap an account to fold it away, tap a holding for its details.
struct HoldingsByAccountSection: View {
    let summary: HoldingsSummary
    let accounts: [Account]
    @AppStorage("collapsedHoldingAccounts") private var collapsedRaw = ""
    @State private var picked: HoldingsSummary.Holding?

    private var groups: [HoldingGroup] { HoldingGroup.make(summary.holdings, accounts: accounts) }
    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        VStack(spacing: 8) {
            SectionTitle("Holdings by account", trailing: "\(summary.holdings.count)")
            ForEach(groups) { g in
                let open = !collapsed.contains(g.id)
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        TileButton(gentle: true) { toggle(g.id) } content: { header(g, open: open) }
                        if open {
                            ForEach(g.rows) { r in
                                Divider().padding(.leading, 74)
                                TileButton(gentle: true) { picked = r } content: {
                                    HoldingRow(h: r).padding(.horizontal, 16).padding(.vertical, 11).contentShape(Rectangle())
                                }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .sheet(item: $picked) { HoldingDetailSheet(h: $0, accountName: HoldingGroup.name(for: $0.accountId, in: accounts)) }
    }

    private func header(_ g: HoldingGroup, open: Bool) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: AccountGroup.investments.symbol, color: AccountGroup.investments.color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.name).font(.body.weight(.semibold)).lineLimit(1)
                Text([g.institution, "\(g.rows.count) holding\(g.rows.count == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                CountingText(money(g.total)).font(.body.weight(.semibold)).monospacedDigit().sensitive()
                if let y = g.ytd, let p = g.ytdPercent {
                    CountingText("\(signedMoney(y)) (\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))%) YTD").font(.caption.weight(.semibold)).foregroundStyle(y >= 0 ? Color.up : Color.down).monospacedDigit().sensitive()
                } else if let gain = g.gain {
                    CountingText(signedMoney(gain)).font(.caption.weight(.semibold)).foregroundStyle(gain >= 0 ? Color.up : Color.down).monospacedDigit().sensitive()
                }
            }
            Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 0 : -90))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func toggle(_ id: String) {
        var s = collapsed
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { collapsedRaw = s.sorted().joined(separator: ",") }
    }
}

/// The breakdown for one holding: what you own, what it's worth, what you paid.
struct HoldingDetailSheet: View {
    let h: HoldingsSummary.Holding
    let accountName: String

    var body: some View {
        let isCash = h.kind == "cash"
        var rows: [BreakdownRow] = [BreakdownRow(title: "Account", value: accountName)]
        if !isCash {
            rows.append(BreakdownRow(title: "Shares", value: h.quantity.formatted(.number.precision(.fractionLength(0...4)))))
            rows.append(BreakdownRow(title: "Price", value: money(h.price, cents: true)))
        }
        rows.append(BreakdownRow(title: "Value", value: money(h.value, cents: true)))
        if let y = h.ytd, let p = h.ytdPercent {
            rows.append(BreakdownRow(title: "This year (YTD)", value: signedMoney(y, cents: true) + " (\(p >= 0 ? "+" : "")\(String(format: "%.1f", p))%)", valueColor: y >= 0 ? .up : .down))
        }
        if let g = h.gain {
            rows.append(BreakdownRow(title: "What you paid", value: money(h.value - g, cents: true)))
            rows.append(BreakdownRow(title: "Gain", value: signedMoney(g, cents: true) + (h.gainPercent.map { " (\($0 >= 0 ? "+" : "")\(String(format: "%.1f", $0))%)" } ?? ""),
                                     valueColor: g >= 0 ? .up : .down))
        }
        rows.append(BreakdownRow(title: "Share of everything you own", value: "\(String(format: "%.1f", h.weight))%", fraction: h.weight / 100))
        return BreakdownSheet(
            title: h.ticker ?? (isCash ? "Cash" : h.name),
            headline: money(h.value, cents: true),
            caption: h.ticker == nil ? accountName : h.name,
            tone: .plan,
            sections: [BreakdownSection(rows: rows)],
            footnote: h.gain == nil && !isCash ? "Your broker doesn't share what you paid for this one, so there's no gain to show." : "From your broker, can be a day behind."
        )
    }
}
