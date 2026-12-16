import Foundation

/// A day-by-day value for one account (GET /accounts/:id/history).
struct AccountHistoryResponse: Decodable, Sendable {
    let snapshots: [Point]
    /// Money added or taken out, when the backend tells us (Folio Desktop's Mac does). Lets a chart leave deposits out of the gain.
    let flows: [ChartFlow]?

    struct Point: Decodable, Sendable {
        let date: String
        let value: String
        var doubleValue: Double { Double(value) ?? 0 }
    }
}
