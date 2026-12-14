//
//  SyncEngineTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class SyncEngineTests: XCTestCase {

    private var container: ModelContainer!
    private var server: FakeMailTM!
    private var sut: SyncEngine!
    private var writer: MailboxWriter!

    override func setUp() async throws {
        container = try makeTestModelContainer()
        server = FakeMailTM()
        let credentials = CredentialStore { _, _ in }
        await credentials.upsert(AccountCredentials(accountId: "acct", address: "a@test.io", password: "p", token: "tok"))
        let client = MailTMClient(session: server.makeSession(),
                                  limiter: RateLimiter(requestsPerSecond: 1000), credentials: credentials)
        writer = MailboxWriter(modelContainer: container)
        sut = SyncEngine(client: client, writer: writer, report: { _, _ in })
    }

    private func ids(_ range: ClosedRange<Int>) -> [String] { range.reversed().map { "m\($0)" } }

    private func storedCount(removed: Bool? = nil) throws -> Int {
        let all = try ModelContext(container).fetch(FetchDescriptor<Message>())
        guard let removed else { return all.count }
        return all.filter { $0.isRemovedFromRemote == removed }.count
    }

    func testFirstSync_fetchesEveryPage() async throws {
        server.messageIds = ids(1...65)
        await sut.sync("acct")
        XCTAssertEqual(server.count("GET /messages?page="), 3)
        XCTAssertEqual(try storedCount(), 65)
    }

    func testIncrementalSync_stopsAtFirstKnownMessage() async throws {
        server.messageIds = ids(1...65)
        await sut.sync("acct")
        server.clearLog()

        server.messageIds = ids(1...66)
        await sut.sync("acct")
        XCTAssertEqual(server.count("GET /messages?page="), 1)
        XCTAssertEqual(try storedCount(), 66)
    }

    func testShrunkServerTotal_triggersFullSyncAndFlagsRemoved() async throws {
        server.messageIds = ids(1...40)
        await sut.sync("acct")

        server.messageIds = ids(2...40)
        await sut.sync("acct")
        XCTAssertEqual(try storedCount(removed: true), 1)
        XCTAssertEqual(try storedCount(), 40)
    }

    func testFullSyncCutOffAtMaxPages_flagsNothing() async throws {
        let limit = SyncEngine.maxPages * MailTMClient.pageSize
        server.messageIds = ids(1...30)
        await sut.sync("acct")

        // The 30 known messages are now beyond the last page that gets fetched.
        server.messageIds = ids(31...(30 + limit)) + ids(1...30)
        await sut.sync("acct", mode: .full)
        XCTAssertEqual(try storedCount(removed: true), 0)
    }

    func testConcurrentRequests_coalesceIntoAtMostTwoRuns() async throws {
        server.messageIds = ids(1...2)
        server.delay = 0.05
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { await self.sut.sync("acct") } }
        }
        XCTAssertLessThanOrEqual(server.count("GET /messages?page="), 2)
    }

    func testDeletingLocally_doesNotCauseAFullSync() async throws {
        server.messageIds = ids(1...40)
        await sut.sync("acct")

        // The user deletes m5: the server loses it too.
        _ = try await writer.delete(remoteId: "m5")
        server.messageIds = ids(1...40).filter { $0 != "m5" }
        server.clearLog()

        await sut.sync("acct")
        XCTAssertEqual(server.count("GET /messages?page="), 1, "An incremental sync reads one page")
        XCTAssertEqual(try storedCount(), 39)
        XCTAssertEqual(try storedCount(removed: true), 0)
    }

    func testDeletingOnAnotherDevice_stillTriggersFullSync() async throws {
        server.messageIds = ids(1...40)
        await sut.sync("acct")

        server.messageIds = ids(1...40).filter { $0 != "m5" }    // deleted elsewhere, we did nothing
        server.clearLog()
        await sut.sync("acct")
        XCTAssertGreaterThan(server.count("GET /messages?page="), 1)
        XCTAssertEqual(try storedCount(removed: true), 1)
    }
}
