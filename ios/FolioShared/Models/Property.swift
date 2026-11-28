import Foundation

/// A home's mortgage and equity: equity, loan-to-value, debt-to-equity, the next payment's split, this year's split and the payoff.
/// Folio gets it from the server; Folio Desktop builds it from the Mac's feed.
struct HomeSummary: Decodable, Sendable, Hashable {
    var value: Double
    var balance: Double
    var equity: Double?
    var ltv: Double?
    var debtToEquity: Double?
    var mortgage: Bool
    var paidOff: Bool?
    var mode: String?
    var accountId: String?
    var rate: Double?
    var payment: Double?
    var escrow: Double?
    var day: Int?
    var asOf: String?
    var lender: String?
    var next: Next?
    var payoff: String?
    var monthsLeft: Int?
    var interestLeft: Double?
    var ytd: Ytd?

    struct Next: Decodable, Sendable, Hashable { var date: String; var principal: Double; var interest: Double; var escrow: Double; var total: Double }
    struct Ytd: Decodable, Sendable, Hashable { var principal: Double; var interest: Double; var since: String? }
}

/// A home, watch or other thing you own (cars are `vehicles`).
struct Property: Decodable, Sendable, Identifiable, Hashable {
    var accountId: String
    var kind: String // home, watch, item
    var name: String
    var details: Details
    var value: Double
    var autoValue: Bool
    var valueSource: String
    var valuedAt: Date?
    var baseValue: Double
    var baseDate: String
    var purchasePrice: Double?
    var purchaseDate: String?
    var index: PriceIndex?
    var home: HomeSummary?
    var id: String { accountId }

    struct PriceIndex: Decodable, Sendable, Hashable { var latest: String; var change: Double }

    struct Details: Codable, Sendable, Hashable {
        var type: String?
        var zip: String?
        var city: String?
        var beds: Double?
        var baths: Double?
        var sqft: Int?
        var lot: String?
        var yearBuilt: Int?
        var condition: String?
        var hoa: Double?
        var updates: String?
        var brand: String?
        var model: String?
        var year: Int?
        var notes: String?
    }
}

struct PropertiesResponse: Decodable, Sendable { let properties: [Property] }
struct PropertyResponse: Decodable, Sendable { let property: Property }

/// What the mortgage form hands back.
struct MortgageInput: Sendable {
    enum Mode: String, Sendable { case manual, linked, none }
    var mode: Mode
    var balance: Double?
    var rate: Double?
    var payment: Double?
    var escrow: Double?
    var day: Int
    var lender: String?
    var accountId: String?
    var paidOff: Bool
}

extension Endpoint {
    static var properties: Endpoint { .get("/properties") }
    static func property(accountId: String) -> Endpoint { .get("/properties/\(accountId)") }

    static func createProperty(kind: String, name: String?, details: Property.Details, value: Double?, purchasePrice: Double?, purchaseDate: String?) -> Endpoint {
        struct Body: Encodable { let kind: String; let name: String?; let details: Property.Details; let value: Double?; let purchasePrice: Double?; let purchaseDate: String? }
        return .post("/properties", body: Body(kind: kind, name: name, details: details, value: value, purchasePrice: purchasePrice, purchaseDate: purchaseDate))
    }

    /// Any of: name, details, your own value, automatic updates on/off, what you paid.
    static func updateProperty(accountId: String, name: String? = nil, details: Property.Details? = nil, value: Double? = nil, auto: Bool? = nil, purchasePrice: Double? = nil, purchaseDate: String? = nil) -> Endpoint {
        struct Body: Encodable { let name: String?; let details: Property.Details?; let value: Double?; let auto: Bool?; let purchasePrice: Double?; let purchaseDate: String? }
        return .patch("/properties/\(accountId)", body: Body(name: name, details: details, value: value, auto: auto, purchasePrice: purchasePrice, purchaseDate: purchaseDate))
    }

    static func setMortgage(accountId: String, _ m: MortgageInput) -> Endpoint {
        struct Body: Encodable { let mode: String; let balance: Double?; let rate: Double?; let payment: Double?; let escrow: Double?; let day: Int?; let lender: String?; let accountId: String?; let paidOff: Bool? }
        let none = m.mode == .none
        return .put("/properties/\(accountId)/mortgage", body: Body(
            mode: m.mode.rawValue, balance: m.mode == .manual ? m.balance : nil, rate: none ? nil : m.rate, payment: none ? nil : m.payment,
            escrow: none ? nil : m.escrow, day: none ? nil : m.day, lender: m.mode == .manual ? m.lender : nil,
            accountId: m.mode == .linked ? m.accountId : nil, paidOff: none ? m.paidOff : nil))
    }
}
