//
//  MailTMClientTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

private actor TokenLog {
    private(set) var saved: [String] = []
    func add(_ token: String) { saved.append(token) }
}

final class MailTMClientTests: XCTestCase {

    private func makeSUT(_ server: FakeMailTM, log: TokenLog = TokenLog()) async -> MailTMClient {
        let credentials = CredentialStore { _, token in await log.add(token) }
        await credentials.upsert(AccountCredentials(accountId: "acct", address: "a@test.io", password: "p", token: "old"))
        return MailTMClient(session: server.makeSession(),
                            limiter: RateLimiter(requestsPerSecond: 1000), credentials: credentials)
    }

    func testParallel401s_refreshTheTokenOnce() async throws {
        let server = FakeMailTM()
        server.token = "new"
        server.delay = 0.05
        server.statusOverride = { _, request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer old" ? 401 : nil
        }
        let log = TokenLog()
        let sut = await makeSUT(server, log: log)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<10 { group.addTask { _ = try await sut.account("acct") } }
            try await group.waitForAll()
        }
        XCTAssertEqual(server.count("POST /token"), 1)
        let saved = await log.saved
        XCTAssertEqual(saved, ["new"])
    }

    func testRateLimited_retriesAndSucceeds() async throws {
        let server = FakeMailTM()
        server.statusOverride = { [unowned server] _, _ in server.log.count == 1 ? 429 : nil }
        _ = try await makeSUT(server).domains()
        XCTAssertEqual(server.log.count, 2)
    }

    func testRateLimited_givesUpAfterThreeRetries() async {
        let server = FakeMailTM()
        server.statusOverride = { _, _ in 429 }
        let sut = await makeSUT(server)
        do {
            _ = try await sut.domains()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MailTMError, .rateLimited)
        }
        XCTAssertEqual(server.log.count, 4)
    }

    func testTakenAddress_hasAReadableMessage() async {
        let server = FakeMailTM()
        server.statusOverride = { _, _ in 422 }
        do {
            _ = try await makeSUT(server).createAccount(address: "a@test.io", password: "p")
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already in use"))
        }
    }
}
