import Foundation

actor APIClient {
    static let shared = APIClient()

    #if DEBUG
    /// Debug builds can target a server on this Mac: launch with `-apiBase http://localhost:3999`.
    private let baseURL: URL = {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-apiBase"), i + 1 < args.count, let u = URL(string: args[i + 1]) { return u }
        return URL(string: "https://folio-finance-api.onrender.com")!
    }()
    #else
    private let baseURL = URL(string: "https://folio-finance-api.onrender.com")!
    #endif

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 90
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        // The server sends timestamps with milliseconds ("…T15:06:06.123Z"), which .iso8601 rejects.
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            let precise = ISO8601DateFormatter()
            precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = precise.date(from: s) ?? ISO8601DateFormatter().date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unrecognized date: \(s)"))
        }
        return d
    }()

    /// Free hosting sleeps when idle; a throwaway request at launch wakes it before the user taps Sign in.
    func warmUp() async {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"))
        req.timeoutInterval = 90
        _ = try? await session.data(for: req)
    }

    func request<T: Decodable>(
        _ endpoint: Endpoint,
        token: String? = nil
    ) async throws -> T {
        try decoder.decode(T.self, from: try await data(endpoint, token: token))
    }

    /// The server's reply exactly as sent, for saving to a file.
    func data(_ endpoint: Endpoint, token: String? = nil) async throws -> Data {
        // Resolve against the base so a query string (?days=90) stays a query instead of being percent-encoded into the path.
        guard let url = URL(string: endpoint.path, relativeTo: baseURL)?.absoluteURL else { throw APIError.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = endpoint.method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = endpoint.body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError where error.code != .cancelled {
            throw APIError.network
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw APIError.unauthorized
        case 409:
            throw APIError.conflict
        default:
            let msg = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error
            throw APIError.server(http.statusCode, msg)
        }
    }
}

private struct ErrorResponse: Decodable {
    let error: String
}
