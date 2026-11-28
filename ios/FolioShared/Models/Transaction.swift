import Foundation

struct Transaction: Identifiable, Codable, Sendable, Hashable {
    let id: String
    let accountId: String
    let accountName: String?
    let amount: String
    let date: String        // YYYY-MM-DD
    let name: String
    let userName: String?
    let merchantName: String?
    let categoryName: String?
    let note: String?
    let isPending: Bool
    let isExcluded: Bool
    /// Why it was excluded (Folio Desktop only; the Mac keeps a reason for every excluded purchase).
    let excludedReason: String?
    let lat: Double?
    let lon: Double?
    let place: String?
    let city: String?
    let region: String?
    /// "online", "in store" or "other", as the bank reports it.
    let paymentChannel: String?
    /// The full price when this purchase is split (then `amount` is your share). Nil when it isn't split.
    let originalAmount: String?
    /// Who paid the rest of a split, if you said.
    let splitWith: String?
    /// Folio Desktop only: 1 = your share of a split, 2 = the other person's share (its own excluded line).
    let splitRole: Int?
    /// Folio Desktop only: the Mac's guess for an uncategorized purchase.
    let suggestedCategory: String?

    private enum CodingKeys: String, CodingKey {
        case id, accountId, accountName, amount, date, name, userName, merchantName
        case categoryName, note, isPending, isExcluded, excludedReason, lat, lon, place, city, region, paymentChannel
        case originalAmount, splitWith, suggestedCategory
        case splitRole = "split"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        accountId = try c.decode(String.self, forKey: .accountId)
        accountName = try c.decodeIfPresent(String.self, forKey: .accountName)
        amount = try c.decode(String.self, forKey: .amount)
        date = try c.decode(String.self, forKey: .date)
        name = try c.decode(String.self, forKey: .name)
        userName = try c.decodeIfPresent(String.self, forKey: .userName)
        merchantName = try c.decodeIfPresent(String.self, forKey: .merchantName)
        categoryName = try c.decodeIfPresent(String.self, forKey: .categoryName)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        isPending = try c.decodeIfPresent(Bool.self, forKey: .isPending) ?? false
        isExcluded = try c.decodeIfPresent(Bool.self, forKey: .isExcluded) ?? false
        excludedReason = try c.decodeIfPresent(String.self, forKey: .excludedReason)
        lat = Self.flexibleDouble(c, .lat)
        lon = Self.flexibleDouble(c, .lon)
        place = try c.decodeIfPresent(String.self, forKey: .place)
        city = try c.decodeIfPresent(String.self, forKey: .city)
        region = try c.decodeIfPresent(String.self, forKey: .region)
        paymentChannel = try c.decodeIfPresent(String.self, forKey: .paymentChannel)
        originalAmount = Self.flexibleDouble(c, .originalAmount).map { String(format: "%.2f", $0) }
        splitWith = try c.decodeIfPresent(String.self, forKey: .splitWith)
        splitRole = try? c.decodeIfPresent(Int.self, forKey: .splitRole)
        suggestedCategory = try c.decodeIfPresent(String.self, forKey: .suggestedCategory)
    }

    /// The server sends coordinates as numeric strings (Postgres numeric) or numbers, or null.
    private static func flexibleDouble(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }

    var decimalAmount: Decimal {
        Decimal(string: amount) ?? 0
    }

    // Plaid: positive = debit (money out), negative = credit (money in)
    var displayAmount: String {
        let abs = Swift.abs(decimalAmount)
        let formatted = abs.formatted(.currency(code: "USD"))
        return decimalAmount > 0 ? "-\(formatted)" : "+\(formatted)"
    }

    var isDebit: Bool { decimalAmount > 0 }

    var doubleAmount: Double { NSDecimalNumber(decimal: decimalAmount).doubleValue }

    var category: String { categoryName ?? (isDebit ? "Other" : "Income") }

    var displayName: String { userName?.nilIfEmpty ?? merchantName ?? name }

    /// Stable key for "this merchant" across transactions.
    var merchantKey: String { displayName.trimmingCharacters(in: .whitespaces).lowercased() }

    var hasCoordinate: Bool { lat != nil && lon != nil }

    /// Your share of a split purchase.
    var isSplit: Bool { splitRole == 1 || (splitRole == nil && originalAmount != nil) }
    /// The other person's share of a split (Folio Desktop shows it as its own crossed-out line).
    var isOthersShare: Bool { splitRole == 2 }
    /// What the bank charged in full: the original price when split, otherwise the amount.
    var fullAmount: Double { abs(originalAmount.flatMap(Double.init) ?? doubleAmount) }

    var displayDate: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        guard let d = formatter.date(from: date) else { return date }
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: d)
    }
}

struct TransactionsResponse: Decodable, Sendable {
    let transactions: [Transaction]
    let total: Int
}
