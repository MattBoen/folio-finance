import Foundation

struct Endpoint {
    let method: String
    let path: String
    let body: Data?

    static func get(_ path: String) -> Endpoint {
        Endpoint(method: "GET", path: path, body: nil)
    }

    static func post<B: Encodable>(_ path: String, body: B) -> Endpoint {
        Endpoint(method: "POST", path: path, body: try? JSONEncoder.snakeCase.encode(body))
    }

    static func patch<B: Encodable>(_ path: String, body: B) -> Endpoint {
        Endpoint(method: "PATCH", path: path, body: try? JSONEncoder.snakeCase.encode(body))
    }

    static func put<B: Encodable>(_ path: String, body: B) -> Endpoint {
        Endpoint(method: "PUT", path: path, body: try? JSONEncoder.snakeCase.encode(body))
    }

    static func delete(_ path: String) -> Endpoint {
        Endpoint(method: "DELETE", path: path, body: nil)
    }
}

extension JSONEncoder {
    static let snakeCase: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
}

// ── Auth ──────────────────────────────────────────────────────────────────────

extension Endpoint {
    static func login(email: String, password: String) -> Endpoint {
        .post("/auth/login", body: ["email": email, "password": password])
    }

    static func register(email: String, password: String) -> Endpoint {
        .post("/auth/register", body: ["email": email, "password": password, "terms_version": AppLinks.termsVersion])
    }

    /// A copy of everything Folio holds about you.
    static var exportMyData: Endpoint { .get("/account/export") }

    static func checkEmail(_ email: String) -> Endpoint {
        .post("/auth/check", body: ["email": email])
    }

    static func refresh(token: String) -> Endpoint {
        struct Body: Encodable { let refreshToken: String }
        return .post("/auth/refresh", body: Body(refreshToken: token))
    }

    static func appleSignIn(identityToken: String, fullName: String?) -> Endpoint {
        struct Body: Encodable { let identityToken: String; let fullName: String? }
        return .post("/auth/apple", body: Body(identityToken: identityToken, fullName: fullName))
    }

    static var me: Endpoint { .get("/auth/me") }

    static func forgotPassword(email: String) -> Endpoint {
        .post("/auth/forgot", body: ["email": email])
    }

    static func resetPassword(email: String, code: String, password: String) -> Endpoint {
        .post("/auth/reset", body: ["email": email, "code": code, "password": password])
    }
}

// ── Plaid ─────────────────────────────────────────────────────────────────────

extension Endpoint {
    static var linkToken: Endpoint {
        .post("/plaid/link/token", body: EmptyBody())
    }

    /// A link token for signing back in to a bank that stopped syncing (Plaid "update mode").
    static func reconnectLinkToken(itemId: String) -> Endpoint {
        struct Body: Encodable { let itemId: String }
        return .post("/plaid/link/token", body: Body(itemId: itemId))
    }

    static func exchangeToken(
        publicToken: String,
        institutionId: String?,
        institutionName: String?,
        accountIds: [String]? = nil
    ) -> Endpoint {
        struct Body: Encodable {
            let publicToken: String
            let institutionId: String?
            let institutionName: String?
            let accountIds: [String]?
        }
        return .post("/plaid/exchange", body: Body(
            publicToken: publicToken,
            institutionId: institutionId,
            institutionName: institutionName,
            accountIds: accountIds
        ))
    }

    /// Pulls new balances and transactions from every connected bank (skips ones synced in the last few minutes).
    static func syncBanks(force: Bool = false) -> Endpoint {
        .post(force ? "/plaid/sync?force=1" : "/plaid/sync", body: EmptyBody())
    }

    static var plaidItems: Endpoint { .get("/plaid/items") }

    static func removePlaidItem(id: String) -> Endpoint {
        .delete("/plaid/items/\(id)")
    }

    static func refreshPlaidItem(id: String) -> Endpoint {
        .post("/plaid/items/\(id)/refresh", body: EmptyBody())
    }
}

// ── Accounts ─────────────────────────────────────────────────────────────────

extension Endpoint {
    static var accounts: Endpoint { .get("/accounts") }

    static func createManualAccount(
        name: String, type: String, subtype: String?, balance: Double, institutionName: String?
    ) -> Endpoint {
        struct Body: Encodable {
            let name: String; let type: String; let subtype: String?
            let balance: Double; let institutionName: String?
        }
        return .post("/accounts/manual", body: Body(
            name: name, type: type, subtype: subtype, balance: balance, institutionName: institutionName
        ))
    }

    static func updateAccount(id: String, name: String, balance: Double, institutionName: String?) -> Endpoint {
        struct Body: Encodable { let name: String; let balance: Double; let institutionName: String? }
        return .patch("/accounts/\(id)", body: Body(name: name, balance: balance, institutionName: institutionName))
    }

    static func renameAccount(id: String, name: String) -> Endpoint {
        struct Body: Encodable { let name: String }
        return .patch("/accounts/\(id)", body: Body(name: name))
    }

    static func deleteAccount(id: String) -> Endpoint { .delete("/accounts/\(id)") }

    /// Permanently deletes the signed-in customer and all of their data.
    static func deleteMyAccount(password: String) -> Endpoint {
        struct Body: Encodable { let password: String }
        return Endpoint(method: "DELETE", path: "/account", body: try? JSONEncoder().encode(Body(password: password)))
    }

    static func setAccountHidden(id: String, hidden: Bool) -> Endpoint {
        struct Body: Encodable { let hidden: Bool }
        return .patch("/accounts/\(id)/hidden", body: Body(hidden: hidden))
    }
}

// ── Transactions ──────────────────────────────────────────────────────────────

extension Endpoint {
    static func transactions(from: String, to: String, accountId: String? = nil, limit: Int = 100) -> Endpoint {
        var path = "/transactions?from=\(from)&to=\(to)&limit=\(limit)"
        if let accountId { path += "&account_id=\(accountId)" }
        return .get(path)
    }

    static func createTransaction(
        accountId: String, amount: Double, kind: String, date: String, name: String, category: String?
    ) -> Endpoint {
        struct Body: Encodable {
            let accountId: String; let amount: Double; let kind: String
            let date: String; let name: String; let category: String?
        }
        return .post("/transactions", body: Body(
            accountId: accountId, amount: amount, kind: kind, date: date, name: name, category: category
        ))
    }

    static func setTransactionExcluded(id: String, excluded: Bool) -> Endpoint {
        struct Body: Encodable { let isExcluded: Bool }
        return .patch("/transactions/\(id)", body: Body(isExcluded: excluded))
    }

    /// Only the fields that are passed change; an empty name or note clears it.
    /// `applyToSimilar` also files every other transaction with the same merchant name under the new category.
    /// `isExcluded`, `excludedReason` and `amount` are only sent by Folio Desktop (its Mac keeps a reason and lets you fix the amount).
    static func updateTransaction(id: String, userName: String?, note: String?, category: String?, applyToSimilar: Bool? = nil,
                                  isExcluded: Bool? = nil, excludedReason: String? = nil, amount: Double? = nil) -> Endpoint {
        struct Body: Encodable {
            let userName: String?; let note: String?; let category: String?; let applyToSimilar: Bool?
            let isExcluded: Bool?; let excludedReason: String?; let amount: Double?
        }
        return .patch("/transactions/\(id)", body: Body(userName: userName, note: note, category: category, applyToSimilar: applyToSimilar,
                                                       isExcluded: isExcluded, excludedReason: excludedReason, amount: amount))
    }

    /// The reasons you can give for leaving a purchase out of spending (Folio Desktop: the Mac's own list).
    static var excludeReasons: Endpoint { .get("/transactions/reasons") }

    static func deleteTransaction(id: String) -> Endpoint { .delete("/transactions/\(id)") }

    /// Folio Desktop: switch accounts in or out of net cash. { accountId: true/false }
    static func setNetCash(_ accounts: [String: Bool]) -> Endpoint {
        struct Body: Encodable { let accounts: [String: Bool] }
        return .put("/accounts/net-cash", body: Body(accounts: accounts))
    }

    /// Split a purchase: `mine` is your share in dollars (the rest is someone else's). Splitting again changes the split.
    static func splitTransaction(id: String, mine: Double, who: String?) -> Endpoint {
        struct Body: Encodable { let mine: Double; let who: String? }
        return .post("/transactions/\(id)/split", body: Body(mine: (mine * 100).rounded() / 100, who: who))
    }

    /// Undo a split: back to the full price.
    static func unsplitTransaction(id: String) -> Endpoint {
        struct Empty: Encodable {}
        return .post("/transactions/\(id)/unsplit", body: Empty())
    }

    static func spendingSummary(from: String, to: String) -> Endpoint {
        .get("/transactions/spending/summary?from=\(from)&to=\(to)")
    }

    /// One investment account's value over time (for the graph when you tap an account).
    static func accountHistory(id: String, days: Int = 365) -> Endpoint {
        .get("/accounts/\(id)/history?days=\(days)")
    }

    static func netWorthHistory(days: Int = 90) -> Endpoint {
        .get("/accounts/net-worth/history?days=\(days)")
    }
}

struct EmptyBody: Encodable {}

// ── Plan: insights, budgets, income, vehicles ─────────────────────────────────

extension Endpoint {
    static var insights: Endpoint { .get("/insights") }
    static var recurring: Endpoint { .get("/insights/recurring") }

    /// Folio Desktop: add a repeating charge by hand. `next` is the date of its next charge.
    static func addRecurring(name: String, amount: Double, frequency: String, next: String, subscription: Bool) -> Endpoint {
        struct Body: Encodable { let name: String; let amount: Double; let frequency: String; let next: String; let subscription: Bool }
        return .post("/insights/recurring", body: Body(name: name, amount: amount, frequency: frequency, next: next, subscription: subscription))
    }

    /// Folio Desktop: remove a repeating charge that was added by hand.
    static func removeRecurring(id: String) -> Endpoint { .delete("/insights/recurring/\(id)") }
    static var holdings: Endpoint { .get("/insights/holdings") }
    static var budgets: Endpoint { .get("/budgets") }
    static var generateBudget: Endpoint { .post("/budgets/generate", body: EmptyBody()) }

    static func saveBudget(_ items: [(category: String, amount: Double)]) -> Endpoint {
        struct Item: Encodable { let category: String; let amount: Double }
        struct Body: Encodable { let items: [Item] }
        return .put("/budgets", body: Body(items: items.map { Item(category: $0.category, amount: $0.amount) }))
    }

    /// Pass nil to go back to the detected income.
    static func setIncome(monthly: Double?) -> Endpoint {
        struct Body: Encodable { let monthly: Double? }
        return .put("/settings/income", body: Body(monthly: monthly))
    }

    static func setBirthYear(_ year: Int?) -> Endpoint {
        struct Body: Encodable { let birthYear: Int? }
        return .put("/settings/profile", body: Body(birthYear: year))
    }

    static func vehicleLookup(vin: String, miles: Int) -> Endpoint {
        struct Body: Encodable { let vin: String; let miles: Int }
        return .post("/vehicles/lookup", body: Body(vin: vin, miles: miles))
    }

    static func vehicleEstimate(year: Int, make: String, model: String, trim: String?, miles: Int, vin: String? = nil) -> Endpoint {
        struct Body: Encodable { let year: Int; let make: String; let model: String; let trim: String?; let miles: Int; let vin: String? }
        return .post("/vehicles/estimate", body: Body(year: year, make: make, model: model, trim: trim, miles: miles, vin: vin))
    }

    static func vehicleTrims(year: Int, make: String, model: String) -> Endpoint {
        func enc(_ v: String) -> String { v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v }
        return .get("/vehicles/trims?year=\(year)&make=\(enc(make))&model=\(enc(model))")
    }

    static func createVehicle(vin: String?, year: Int, make: String, model: String, trim: String?, miles: Int, value: Double, annualMiles: Int? = nil) -> Endpoint {
        struct Body: Encodable {
            let vin: String?; let year: Int; let make: String; let model: String
            let trim: String?; let miles: Int; let value: Double; let annualMiles: Int?
        }
        return .post("/vehicles", body: Body(vin: vin, year: year, make: make, model: model, trim: trim, miles: miles, value: value, annualMiles: annualMiles))
    }

    static func vehicleDetails(accountId: String) -> Endpoint { .get("/vehicles/\(accountId)") }

    /// Change any of the odometer, yearly miles or value. `reestimate` recomputes the value from the car's details.
    static func updateVehicle(accountId: String, miles: Int? = nil, annualMiles: Int? = nil, value: Double? = nil, reestimate: Bool? = nil) -> Endpoint {
        struct Body: Encodable { let miles: Int?; let annualMiles: Int?; let value: Double?; let reestimate: Bool? }
        return .patch("/vehicles/\(accountId)", body: Body(miles: miles, annualMiles: annualMiles, value: value, reestimate: reestimate))
    }
}

// ── Ask ───────────────────────────────────────────────────────────────────────

extension Endpoint {
    static var askSettings: Endpoint { .get("/settings/ask") }

    static func setAskEnabled(_ enabled: Bool) -> Endpoint {
        struct Body: Encodable { let enabled: Bool }
        return .put("/settings/ask", body: Body(enabled: enabled))
    }

    static func ask(messages: [(role: String, content: String)]) -> Endpoint {
        struct Msg: Encodable { let role: String; let content: String }
        struct Body: Encodable { let messages: [Msg] }
        return .post("/ask", body: Body(messages: messages.map { Msg(role: $0.role, content: $0.content) }))
    }

    static func confirmProposal(id: String) -> Endpoint {
        struct Body: Encodable { let proposalId: String }
        return .post("/ask/confirm", body: Body(proposalId: id))
    }

    static func dismissProposal(id: String) -> Endpoint {
        struct Body: Encodable { let proposalId: String }
        return .post("/ask/dismiss", body: Body(proposalId: id))
    }
}
