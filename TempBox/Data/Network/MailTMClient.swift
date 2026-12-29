//
//  MailTMClient.swift
//  TempBox — Core v5
//
//  Stateless, Sendable REST client for https://api.mail.tm
//   • every call is rate-limited (RateLimiter)
//   • 429 → back off 1s and retry (max 3)
//   • 401 on an authenticated call → refresh token once via CredentialStore and retry
//   • list endpoints request JSON-LD so we get hydra:totalItems for paging
//

import Foundation

enum MailTMError: Error, LocalizedError, Sendable, Equatable {
    case unauthorized, notFound, rateLimited, unprocessable(String), http(Int), invalidResponse, noDomains

    var errorDescription: String? {
        switch self {
        case .unauthorized:    "Authentication required"
        case .notFound:        "Resource not found"
        case .rateLimited:     "Rate limit exceeded. Please wait before making another request."
        case .unprocessable:   "This address is already in use, you can login to this address."
        case .http(let code):  (500...599).contains(code) ? "Server error" : "HTTP Error \(code)"
        case .invalidResponse: "Invalid response from server"
        case .noDomains:       "mail.tm has no domains available right now, so new addresses can't be created."
        }
    }
}

struct MailTMClient: Sendable {
    static let baseURL = URL(string: "https://api.mail.tm")!
    static let pageSize = 30   // fixed by the server

    let session: URLSession
    let limiter: RateLimiter
    let credentials: CredentialStore

    init(session: URLSession = .shared, limiter: RateLimiter, credentials: CredentialStore) {
        self.session = session
        self.limiter = limiter
        self.credentials = credentials
    }

    // MARK: Public endpoints

    func domains(page: Int = 1) async throws -> HydraCollection<DomainDTO> {
        try await send(path: "/domains", query: ["page": "\(page)"], ld: true)
    }

    func createAccount(address: String, password: String) async throws -> AccountDTO {
        try await send(path: "/accounts", method: "POST", body: Credentials(address: address, password: password))
    }

    func token(address: String, password: String) async throws -> TokenDTO {
        try await send(path: "/token", method: "POST", body: Credentials(address: address, password: password))
    }

    // MARK: Authenticated endpoints (accountId selects the token)

    func account(_ accountId: String) async throws -> AccountDTO {
        try await send(path: "/accounts/\(accountId)", account: accountId)
    }

    func deleteAccount(_ accountId: String) async throws {
        let _: EmptyResponse = try await send(path: "/accounts/\(accountId)", method: "DELETE", account: accountId)
    }

    func messages(accountId: String, page: Int) async throws -> HydraCollection<MessageSummaryDTO> {
        try await send(path: "/messages", query: ["page": "\(page)"], account: accountId, ld: true)
    }

    func message(id: String, accountId: String) async throws -> MessageDetailDTO {
        try await send(path: "/messages/\(id)", account: accountId)
    }

    func setSeen(_ seen: Bool, messageId: String, accountId: String) async throws {
        let _: EmptyResponse = try await send(path: "/messages/\(messageId)", method: "PATCH",
                                              body: SeenPatch(seen: seen), account: accountId,
                                              contentType: "application/merge-patch+json")
    }

    func deleteMessage(id: String, accountId: String) async throws {
        let _: EmptyResponse = try await send(path: "/messages/\(id)", method: "DELETE", account: accountId)
    }

    /// Raw bytes (EML source / attachment). `path` is the API-relative downloadUrl.
    func download(path: String, accountId: String) async throws -> Data {
        let req = try await request(path: path, method: "GET", query: [:], body: nil as Credentials?,
                                    account: accountId, accept: "*/*", contentType: nil)
        return try await perform(req, account: accountId, retries: 3)
    }

    // MARK: Core

    private struct EmptyResponse: Decodable, Sendable {}

    private func send<Body: Encodable & Sendable, Out: Decodable>(
        path: String, method: String = "GET", query: [String: String] = [:],
        body: Body?, account: String? = nil, ld: Bool = false,
        contentType: String = "application/json"
    ) async throws -> Out {
        let req = try await request(path: path, method: method, query: query, body: body, account: account,
                                    accept: ld ? "application/ld+json" : "application/json",
                                    contentType: contentType)
        let data = try await perform(req, account: account, retries: 3)
        if Out.self == EmptyResponse.self { return EmptyResponse() as! Out }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .mailTM
        return try decoder.decode(Out.self, from: data)
    }

    private func send<Out: Decodable>(
        path: String, method: String = "GET", query: [String: String] = [:],
        account: String? = nil, ld: Bool = false
    ) async throws -> Out {
        try await send(path: path, method: method, query: query, body: nil as Credentials?, account: account, ld: ld)
    }

    private func request<Body: Encodable>(path: String, method: String, query: [String: String], body: Body?,
                                          account: String?, accept: String, contentType: String?) async throws -> URLRequest {
        var comps = URLComponents(url: Self.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        if let account {
            guard let creds = await credentials.credentials(for: account) else { throw MailTMError.unauthorized }
            req.setValue("Bearer \(creds.token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func perform(_ request: URLRequest, account: String?, retries: Int, didRefresh: Bool = false) async throws -> Data {
        try await limiter.acquire()
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MailTMError.invalidResponse }

        switch http.statusCode {
        case 200...204:
            return data
        case 401 where account != nil && !didRefresh:
            let token = try await credentials.refreshToken(for: account!, using: self)
            var retry = request
            retry.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await perform(retry, account: account, retries: retries, didRefresh: true)
        case 401: throw MailTMError.unauthorized
        case 404: throw MailTMError.notFound
        case 422: throw MailTMError.unprocessable(String(decoding: data, as: UTF8.self))
        case 429 where retries > 0:
            await limiter.penalize(.seconds(1))
            return try await perform(request, account: account, retries: retries - 1, didRefresh: didRefresh)
        case 429: throw MailTMError.rateLimited
        default: throw MailTMError.http(http.statusCode)
        }
    }
}
