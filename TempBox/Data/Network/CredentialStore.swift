//
//  CredentialStore.swift
//  TempBox — Core v5
//
//  In-memory, actor-isolated source of tokens for the network layer, so background
//  actors never have to read `Address` models to get a token.
//
//  Loaded at launch from the library store; kept up to date by AddressService on
//  add/remove/import. Token refresh (on 401) happens here, coalesced so 10
//  concurrent 401s for the same account trigger ONE POST /token.
//
//  Recommended follow-up: move password+token out of SwiftData (which is synced to
//  iCloud as plain fields) into the Keychain (kSecAttrSynchronizable for iCloud Keychain).
//  The persist hook below is the only place that would change.
//

import Foundation

struct AccountCredentials: Sendable, Hashable {
    var accountId: String
    var address: String
    var password: String
    var token: String
}

actor CredentialStore {
    private var byAccount: [String: AccountCredentials] = [:]
    private var refreshing: [String: Task<String, Error>] = [:]

    /// Called after a successful token refresh so the new token survives relaunch.
    private let persist: @Sendable (_ accountId: String, _ token: String) async -> Void

    init(persist: @escaping @Sendable (String, String) async -> Void) {
        self.persist = persist
    }

    func load(_ all: [AccountCredentials]) {
        byAccount = Dictionary(all.map { ($0.accountId, $0) }, uniquingKeysWith: { _, new in new })
    }

    func upsert(_ c: AccountCredentials) { byAccount[c.accountId] = c }
    func remove(accountId: String) { byAccount[accountId] = nil }
    func credentials(for accountId: String) -> AccountCredentials? { byAccount[accountId] }
    func allAccountIds() -> [String] { Array(byAccount.keys) }

    /// Re-authenticates with address+password. Concurrent callers share one request.
    func refreshToken(for accountId: String, using client: MailTMClient) async throws -> String {
        if let task = refreshing[accountId] { return try await task.value }
        guard let creds = byAccount[accountId] else { throw MailTMError.unauthorized }

        let task = Task<String, Error> {
            let dto = try await client.token(address: creds.address, password: creds.password)
            return dto.token
        }
        refreshing[accountId] = task
        defer { refreshing[accountId] = nil }

        let token = try await task.value
        byAccount[accountId]?.token = token
        await persist(accountId, token)
        return token
    }
}
