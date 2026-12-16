import Foundation

struct PlaidItem: Identifiable, Codable, Sendable {
    let id: String
    let institutionName: String?
    let status: ItemStatus
    let createdAt: Date
    let lastSyncedAt: Date?
    let accountCount: Int?

    enum ItemStatus: String, Codable, Sendable {
        case active
        case loginRequired = "login_required"
        case error
    }
}

struct PlaidItemsResponse: Decodable {
    let items: [PlaidItem]
}

struct LinkTokenResponse: Decodable, Sendable {
    let linkToken: String
    let expiration: String
}

struct NetWorthSnapshot: Decodable, Sendable {
    let date: String
    let netWorth: String
    let totalAssets: String
    let totalLiabilities: String
    /// Investment-account total that day; absent on older snapshots.
    let invested: String?

    var netWorthDecimal: Decimal { Decimal(string: netWorth) ?? 0 }
    var assetsDecimal: Decimal   { Decimal(string: totalAssets) ?? 0 }
    var liabilitiesDecimal: Decimal { Decimal(string: totalLiabilities) ?? 0 }
}

struct NetWorthHistoryResponse: Decodable, Sendable {
    let snapshots: [NetWorthSnapshot]
    /// Money added or taken out, and the Mac's own gain figures per range. Only Folio Desktop sends these; elsewhere they're nil and charts work as before.
    let flows: [ChartFlow]?
    let stats: [String: ChartStat]?
    /// Extra curves keyed by range name ("1D", "3Y", "5Y"), for the ranges the daily snapshots can't draw.
    let extra: [String: [ChartPoint]]?
}

struct ChartPoint: Decodable, Sendable { let t: Double; let v: Double }

struct ChartFlow: Decodable, Sendable { let date: String; let amount: Double }
struct ChartStat: Decodable, Sendable { let change: Double; let pct: Double? }

/// Gain over a stretch with deposits left out (Modified Dietz): the change in value minus money added, over the starting balance plus the money added, weighted by how long it was in.
func moneyWeightedGain(first: (date: Date, value: Double), last: (date: Date, value: Double), flows: [(date: Date, amount: Double)]) -> (change: Double, pct: Double)? {
    let inRange = flows.filter { $0.date > first.date && $0.date <= last.date }
    guard !inRange.isEmpty else { return nil }
    let total = last.date.timeIntervalSince(first.date); guard total > 0 else { return nil }
    let net = inRange.reduce(0) { $0 + $1.amount }
    let weighted = inRange.reduce(0) { $0 + $1.amount * (last.date.timeIntervalSince($1.date) / total) }
    let change = last.value - first.value - net, base = first.value + weighted
    return (change, base > 0.5 ? change / base : 0)
}

/// One mark per day for money added or taken out; a transfer between your own accounts nets to zero and is left out.
func flowMarks(_ flows: [ChartFlow]?, from: Date?) -> [(date: Date, amount: Double)] {
    guard let flows, let from else { return [] }
    return Dictionary(grouping: flows, by: { $0.date }).compactMap { day, fs -> (date: Date, amount: Double)? in
        let a = fs.reduce(0) { $0 + $1.amount }; guard abs(a) >= 1, let d = parseDay(day), d > from else { return nil }; return (d, a)
    }.sorted { $0.date < $1.date }
}
