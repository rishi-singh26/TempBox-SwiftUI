//
//  MailboxWriterTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

private extension MailboxWriter {
    func runsOffMainThread() -> Bool { !Thread.isMainThread }
}

@MainActor
final class MailboxWriterTests: XCTestCase {

    private var container: ModelContainer!
    private var sut: MailboxWriter!

    override func setUp() async throws {
        container = try makeTestModelContainer()
        sut = MailboxWriter(modelContainer: container)
    }

    private func dto(_ id: String, subject: String = "Subject", seen: Bool = false) -> MessageSummaryDTO {
        FakeMailTM.decode(FakeMailTM.summary(id, subject: subject, seen: seen))
    }

    private func messages() throws -> [Message] {
        try ModelContext(container).fetch(FetchDescriptor<Message>(sortBy: [SortDescriptor(\.remoteId)]))
    }

    private func counts() throws -> [Int] {
        let state = try ModelContext(container).fetch(FetchDescriptor<MailboxState>()).first
        return [state?.totalCount ?? -1, state?.unreadCount ?? -1]
    }

    func testRunsOffTheMainThread() async {
        let offMain = await sut.runsOffMainThread()
        XCTAssertTrue(offMain)
    }

    func testUpsert_insertsAndCounts() async throws {
        let result = try await sut.upsertHeaders([dto("m1"), dto("m2", seen: true)], addressId: "acct")
        XCTAssertEqual(result.insertedIds, ["m1", "m2"])
        XCTAssertFalse(result.reachedKnownMessage)
        XCTAssertEqual(try counts(), [2, 1])
    }

    func testUpsert_unchangedIsNoOp_changedUpdates() async throws {
        _ = try await sut.upsertHeaders([dto("m1")], addressId: "acct")
        let same = try await sut.upsertHeaders([dto("m1")], addressId: "acct")
        XCTAssertEqual(same.updatedCount, 0)
        XCTAssertTrue(same.reachedKnownMessage)

        let changed = try await sut.upsertHeaders([dto("m1", subject: "Héllo")], addressId: "acct")
        XCTAssertEqual(changed.updatedCount, 1)
        XCTAssertEqual(try messages().count, 1)
        XCTAssertTrue(try messages()[0].searchKey.contains("hello"))
    }

    func testSetSeenAndDelete_keepCountersCurrent() async throws {
        _ = try await sut.upsertHeaders([dto("m1"), dto("m2")], addressId: "acct")
        try await sut.setSeen(remoteId: "m1", seen: true)
        XCTAssertEqual(try counts(), [2, 1])
        _ = try await sut.delete(remoteId: "m2")
        XCTAssertEqual(try counts(), [1, 0])
    }

    func testStoreBody_savesRecipientsAndUpdatesUnreadCount() async throws {
        _ = try await sut.upsertHeaders([dto("m1")], addressId: "acct")
        var json = FakeMailTM.detail("m1")
        json["seen"] = true
        try await sut.storeBody(FakeMailTM.decode(json))

        let body = try XCTUnwrap(messages()[0].body)
        XCTAssertEqual(body.htmlString, "<p>one</p><p>two</p>")
        XCTAssertEqual(body.cc.map(\.address), ["c@test.io"])
        XCTAssertEqual(body.bcc.map(\.address), ["b@test.io"])
        XCTAssertEqual(try counts(), [1, 0])
    }

    func testMarkRemovedFromRemote_flagsOnlyMissing() async throws {
        _ = try await sut.upsertHeaders([dto("m1"), dto("m2")], addressId: "acct")
        try await sut.markRemovedFromRemote(addressId: "acct", serverIds: ["m1"])
        XCTAssertEqual(try messages().map(\.isRemovedFromRemote), [false, true])
    }

    func testDeleteAll_removesMessagesBodiesAndState() async throws {
        _ = try await sut.upsertHeaders([dto("m1")], addressId: "acct")
        try await sut.storeBody(FakeMailTM.decode(FakeMailTM.detail("m1")))
        try await sut.deleteAll(addressId: "acct")
        XCTAssertTrue(try messages().isEmpty)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MessageBody>()), 0)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MailboxState>()), 0)
    }
}
