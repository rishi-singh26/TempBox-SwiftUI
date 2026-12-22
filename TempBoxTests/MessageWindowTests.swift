//
//  MessageWindowTests.swift
//  TempBoxTests
//
//  The single-message window (macOS only): its identity value and how its WindowState behaves.
//

#if os(macOS)
import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class MessageWindowTests: XCTestCase {

    private var server: FakeMailTM!
    private var environment: AppEnvironment!
    private var store: AddressStore!

    override func setUp() async throws {
        try await super.setUp()
        server = FakeMailTM()
        environment = AppEnvironment(container: try makeTestModelContainer(), session: server.makeSession())
        store = AddressStore(environment: environment, addressService: MockAddressService(),
                             networkMonitor: NetworkMonitor(fixedIsConnected: true))
    }

    override func tearDown() async throws {
        store = nil
        environment = nil
        server = nil
        try await super.tearDown()
    }

    // MARK: - MessageWindowValue

    func testValue_codableRoundTrip() throws {
        let value = MessageWindowValue(remoteId: "m1", addressId: "acct")
        let decoded = try JSONDecoder().decode(MessageWindowValue.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded, value)
    }

    func testValue_sameIds_areEqual_soTheWindowIsReused() {
        let a = MessageWindowValue(remoteId: "m1", addressId: "acct")
        let b = MessageWindowValue(remoteId: "m1", addressId: "acct")
        XCTAssertEqual(a, b)
        XCTAssertEqual(Set([a, b]).count, 1)
    }

    func testValue_differentMessageOrAddress_areDifferent() {
        let base = MessageWindowValue(remoteId: "m1", addressId: "acct")
        XCTAssertNotEqual(base, MessageWindowValue(remoteId: "m2", addressId: "acct"))
        XCTAssertNotEqual(base, MessageWindowValue(remoteId: "m1", addressId: "other"))
    }

    func testValue_windowId_matchesTheSceneId() {
        XCTAssertEqual(MessageWindowValue.windowId, "message")
    }

    // MARK: - Selection order used by the window

    func testSelectingAddressFirst_thenMessage_keepsBoth() async throws {
        let sut = WindowState(store: store)
        let message = try await addMessage()
        sut.selectedAddress = makeAddress(id: "acct")
        sut.selectedMessage = message
        XCTAssertEqual(sut.selectedAddress?.id, "acct")
        XCTAssertEqual(sut.selectedMessage?.remoteId, "m1")
    }

    func testSelectingMessageThenAddress_losesTheMessage() async throws {
        // Why the window must select the address first.
        let sut = WindowState(store: store)
        sut.selectedMessage = try await addMessage()
        sut.selectedAddress = makeAddress(id: "acct")
        XCTAssertNil(sut.selectedMessage)
    }

    func testOpeningUnreadMessage_marksItRead() async throws {
        let sut = WindowState(store: store)
        let message = try await addMessage(seen: false)
        sut.selectedAddress = makeAddress(id: "acct")
        sut.selectedMessage = message
        let done = await waitUntil { self.storedMessages().first?.isSeen == true }
        XCTAssertTrue(done)
    }

    // MARK: - Window closes when the email goes away

    func testDeleteInMainWindow_clearsMessageWindowSelection() async throws {
        let main = WindowState(store: store)
        let messageWindow = WindowState(store: store)
        let message = try await addMessage()
        main.selectedAddress = makeAddress(id: "acct")
        main.selectedMessage = message
        messageWindow.selectedAddress = makeAddress(id: "acct")
        messageWindow.selectedMessage = message
        await store.deleteMessage(message: message)
        XCTAssertNil(messageWindow.selectedMessage)
    }

    func testDeleteOtherMessage_keepsMessageWindowSelection() async throws {
        let sut = WindowState(store: store)
        sut.selectedAddress = makeAddress(id: "acct")
        sut.selectedMessage = try await addMessage()
        sut.messageWasRemoved(remoteId: "another")
        XCTAssertNotNil(sut.selectedMessage)
    }

    func testAddressRemoval_clearsMessageWindowSelection() async throws {
        let sut = WindowState(store: store)
        sut.selectedAddress = makeAddress(id: "acct")
        sut.selectedMessage = try await addMessage()
        await store.permanentlyDelete(makeAddress(id: "acct"))
        XCTAssertNil(sut.selectedMessage)
    }

    func testClosedMessageWindow_isNotKeptAlive() {
        var window: WindowState? = WindowState(store: store)
        weak let closed = window
        window = nil
        XCTAssertNil(closed)
    }

    // MARK: - fixtures

    /// Read by default: selecting an unread one starts a background request.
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
#endif
