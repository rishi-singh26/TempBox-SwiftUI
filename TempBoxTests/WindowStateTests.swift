//
//  WindowStateTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class WindowStateTests: XCTestCase {

    private var addressService: MockAddressService!
    private var server: FakeMailTM!
    private var environment: AppEnvironment!
    private var store: AddressStore!

    override func setUp() async throws {
        try await super.setUp()
        addressService = MockAddressService()
        server = FakeMailTM()
        environment = AppEnvironment(container: try makeTestModelContainer(), session: server.makeSession())
        store = AddressStore(environment: environment, addressService: addressService,
                             networkMonitor: NetworkMonitor(fixedIsConnected: true))
    }

    override func tearDown() async throws {
        store = nil
        addressService = nil
        environment = nil
        server = nil
        try await super.tearDown()
    }

    // MARK: - selection

    func testSelectingUnreadMessage_marksItReadHereAndOnServer() async throws {
        let sut = WindowState(store: store)
        sut.selectedMessage = try await addMessage(seen: false)
        let done = await waitUntil { self.storedMessages().first?.isSeen == true && self.server.count("PATCH") == 1 }
        XCTAssertTrue(done)
    }

    func testSelectNeighbor_doesNotMarkReadUntilConfirmed() async throws {
        let sut = WindowState(store: store)
        let message = try await addMessage(seen: false)
        sut.selectNeighbor(message)
        XCTAssertEqual(sut.selectedMessage?.remoteId, message.remoteId)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.count("PATCH"), 0, "A message passed by quick taps stays unread")
        XCTAssertFalse(storedMessages().first?.isSeen ?? true)

        sut.markSeenIfStillOpen(remoteId: message.remoteId)
        let done = await waitUntil { self.storedMessages().first?.isSeen == true && self.server.count("PATCH") == 1 }
        XCTAssertTrue(done)
    }

    func testMarkSeenIfStillOpen_ignoresAnotherMessage() async throws {
        let sut = WindowState(store: store)
        sut.selectNeighbor(try await addMessage(seen: false))
        sut.markSeenIfStillOpen(remoteId: "someone-else")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.count("PATCH"), 0)
    }

    func testSelectNeighbor_doesNotAffectLaterSelections() async throws {
        let sut = WindowState(store: store)
        sut.selectNeighbor(try await addMessage(seen: true))
        sut.selectedMessage = nil
        sut.selectedMessage = try await addMessage(seen: false)
        let done = await waitUntil { self.server.count("PATCH") == 1 }
        XCTAssertTrue(done, "A normal selection still marks the message read at once")
    }

    func testChangingAddress_clearsMessage() async throws {
        let sut = WindowState(store: store)
        sut.selectedMessage = try await addMessage()
        sut.selectedAddress = makeAddress(id: "other")
        XCTAssertNil(sut.selectedMessage)
    }

    func testWindows_selectIndependently() async throws {
        let first = WindowState(store: store)
        let second = WindowState(store: store)
        first.selectedAddress = makeAddress(id: "a")
        second.selectedAddress = makeAddress(id: "b")
        second.show(error: "Boom")
        XCTAssertEqual(first.selectedAddress?.id, "a")
        XCTAssertEqual(second.selectedAddress?.id, "b")
        XCTAssertFalse(first.showError)
    }

    func testUpdateMessageSelection_setsAddressAndMessage() async throws {
        let sut = WindowState(store: store)
        let message = try await addMessage()
        environment.container.mainContext.insert(makeAddress(id: "acct"))
        sut.updateMessageSelection(message: message)
        XCTAssertEqual(sut.selectedAddress?.id, "acct")
        XCTAssertEqual(sut.selectedMessage?.remoteId, "m1")
    }

    func testUpdateMessageSelection_nilMessage_noChange() {
        let sut = WindowState(store: store)
        sut.updateMessageSelection(message: nil)
        XCTAssertNil(sut.selectedAddress)
    }

    // MARK: - removals

    func testDeleteMessage_clearsItInEveryWindow() async throws {
        let first = WindowState(store: store)
        let second = WindowState(store: store)
        let message = try await addMessage()
        first.selectedMessage = message
        second.selectedMessage = message
        await store.deleteMessage(message: message)
        XCTAssertNil(first.selectedMessage)
        XCTAssertNil(second.selectedMessage)
        XCTAssertTrue(storedMessages().isEmpty)
        XCTAssertEqual(server.count("DELETE /messages/m1"), 1)
    }

    func testPermanentlyDelete_clearsAddressAndMessageInEveryWindow() async throws {
        let first = WindowState(store: store)
        let second = WindowState(store: store)
        first.selectedAddress = makeAddress(id: "acct")
        second.selectedAddress = makeAddress(id: "acct")
        second.selectedMessage = try await addMessage()
        await store.permanentlyDelete(makeAddress(id: "acct"))
        XCTAssertNil(first.selectedAddress)
        XCTAssertNil(second.selectedAddress)
        XCTAssertNil(second.selectedMessage)
    }

    func testAddressRemoval_keepsUnifiedInboxOpen() async throws {
        let sut = WindowState(store: store)
        sut.showUnifiedInbox = true
        sut.selectedAddress = makeAddress(id: "acct")
        sut.selectedMessage = try await addMessage()
        await store.permanentlyDelete(makeAddress(id: "acct"))
        XCTAssertNil(sut.selectedMessage)
        XCTAssertEqual(sut.selectedAddress?.id, KUnifiedInboxId)
    }

    func testDeleteAddressFromServer_failure_keepsSelection() async throws {
        let sut = WindowState(store: store)
        sut.selectedMessage = try await addMessage()
        addressService.deleteAddressFromServerResult = "Server error"
        let result = await store.deleteAddressFromServer(makeAddress(id: "acct"))
        XCTAssertEqual(result, "Server error")
        XCTAssertNotNil(sut.selectedMessage)
    }

    func testDeleteAddressFromServer_success_keepsOtherAddresses() async throws {
        let sut = WindowState(store: store)
        sut.selectedMessage = try await addMessage()
        _ = await store.deleteAddressFromServer(makeAddress(id: "someone-else"))
        XCTAssertNotNil(sut.selectedMessage)
    }

    func testStore_doesNotKeepClosedWindowsAlive() {
        var window: WindowState? = WindowState(store: store)
        weak let closed = window
        XCTAssertNotNil(closed)
        window = nil
        XCTAssertNil(closed)
    }

    // MARK: - errors

    func testShowAndClearError() {
        let sut = WindowState(store: store)
        sut.show(error: "Boom")
        XCTAssertTrue(sut.showError)
        XCTAssertEqual(sut.errorMessage, "Boom")
        sut.clearError()
        XCTAssertFalse(sut.showError)
        XCTAssertNil(sut.errorMessage)
    }

    // MARK: - fixtures

    /// One message, returned as the views would see it. Read by default: selecting an unread one
    /// starts a background request that would reach the next test's server.
    private func addMessage(seen: Bool = true) async throws -> Message {
        await environment.credentials.upsert(
            AccountCredentials(accountId: "acct", address: "acct@test.io", password: "p", token: "tok"))
        _ = try await environment.writer.upsertHeaders(
            [FakeMailTM.decode(FakeMailTM.summary("m1", seen: seen))], addressId: "acct")
        return try XCTUnwrap(environment.container.mainContext.fetch(FetchDescriptor<Message>()).first)
    }

    private func storedMessages() -> [Message] {
        (try? ModelContext(environment.container).fetch(FetchDescriptor<Message>())) ?? []
    }
}
