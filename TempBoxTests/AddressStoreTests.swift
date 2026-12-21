//
//  AddressStoreTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class AddressStoreTests: XCTestCase {

    private var addressService: MockAddressService!
    private var server: FakeMailTM!
    private var environment: AppEnvironment!

    override func setUp() async throws {
        try await super.setUp()
        addressService = MockAddressService()
        server = FakeMailTM()
        environment = AppEnvironment(container: try makeTestModelContainer(), session: server.makeSession())
    }

    override func tearDown() async throws {
        addressService = nil
        environment = nil
        server = nil
        try await super.tearDown()
    }

    private func makeSUT(isConnected: Bool? = true) -> AddressStore {
        AddressStore(environment: environment, addressService: addressService,
                     networkMonitor: NetworkMonitor(fixedIsConnected: isConnected))
    }

    // MARK: - remote images

    func testShowsRemoteImages_combinesGlobalAddressAndOneOff() throws {
        let sut = makeSUT()
        let context = environment.container.mainContext
        context.insert(makeAddress(id: "allowed"))
        let blocked = makeAddress(id: "blocked")
        blocked.blocksRemoteImages = true
        context.insert(blocked)
        try context.save()
        let viewModel = MessageDetailViewModel()
        let fromAllowed = Message(remoteId: "m1", addressId: "allowed")
        let fromBlocked = Message(remoteId: "m2", addressId: "blocked")

        XCTAssertTrue(viewModel.showsRemoteImages(for: fromAllowed, global: true, store: sut))
        XCTAssertFalse(viewModel.showsRemoteImages(for: fromAllowed, global: false, store: sut))
        XCTAssertFalse(viewModel.showsRemoteImages(for: fromBlocked, global: true, store: sut))
        XCTAssertFalse(viewModel.showsRemoteImages(for: fromBlocked, global: false, store: sut))

        viewModel.imagesShownForMessageId = "m2"
        XCTAssertTrue(viewModel.showsRemoteImages(for: fromBlocked, global: true, store: sut))
        XCTAssertTrue(viewModel.showsRemoteImages(for: fromBlocked, global: false, store: sut))
        XCTAssertFalse(viewModel.showsRemoteImages(for: fromAllowed, global: false, store: sut))
    }

    // MARK: - refresh

    func testFetchMessages_storesMessagesAndClearsSpinner() async throws {
        let sut = makeSUT()
        try await addAccount("acct")
        server.messageIds = ["m1"]
        await sut.fetchMessages(for: makeAddress(id: "acct"))
        XCTAssertEqual(storedMessages().map(\.remoteId), ["m1"])
        XCTAssertFalse(sut.isFetching("acct"))
        XCTAssertFalse(sut.fetchFailed("acct"))
    }

    func testFetchMessages_serverError_marksFailed() async throws {
        let sut = makeSUT()
        try await addAccount("acct")
        server.statusOverride = { _, _ in 500 }
        await sut.fetchMessages(for: makeAddress(id: "acct"))
        XCTAssertTrue(sut.fetchFailed("acct"))
    }

    func testFetchMessages_offline_doesNothing() async throws {
        let sut = makeSUT(isConnected: false)
        try await addAccount("acct")
        await sut.fetchMessages(for: makeAddress(id: "acct"))
        XCTAssertTrue(server.log.isEmpty)
    }

    func testReconcile_loadsCredentialsForAddressWithoutToken() async throws {
        let sut = makeSUT()
        environment.container.mainContext.insert(makeAddress(id: "synced", token: ""))
        try environment.container.mainContext.save()
        await sut.reconcile()
        let credentials = await environment.credentials.credentials(for: "synced")
        XCTAssertEqual(credentials?.password, "pass123")
    }

    // MARK: - messages

    func testSelectingUnreadMessage_marksItReadHereAndOnServer() async throws {
        let sut = makeSUT()
        let message = try await addMessage()
        sut.selectedMessage = message
        let done = await waitUntil { self.storedMessages().first?.isSeen == true && self.server.count("PATCH") == 1 }
        XCTAssertTrue(done)
    }

    func testMarkRead_serverFailure_rollsBack() async throws {
        let sut = makeSUT()
        let message = try await addMessage()
        server.statusOverride = { _, _ in 500 }
        await sut.updateMessageSeenStatus(messageData: message)
        XCTAssertEqual(storedMessages().first?.isSeen, false)
    }

    func testDeleteMessage_removesItAndClearsSelection() async throws {
        let sut = makeSUT()
        let message = try await addMessage()
        sut.selectedMessage = message
        await sut.deleteMessage(message: message)
        XCTAssertNil(sut.selectedMessage)
        XCTAssertTrue(storedMessages().isEmpty)
        XCTAssertEqual(server.count("DELETE /messages/m1"), 1)
    }

    func testPermanentlyDelete_clearsSelectionOfThatAddress() async throws {
        let sut = makeSUT()
        sut.selectedMessage = try await addMessage()
        await sut.permanentlyDelete(makeAddress(id: "acct"))
        XCTAssertNil(sut.selectedMessage)
    }

    func testDownloadAttachment_ignoresDirectoriesInFileName() async throws {
        let sut = makeSUT()
        try await addAccount("acct")
        let attachment = AttachmentInfo(id: "at1", filename: "../../escape.txt", contentType: "text/plain",
                                        size: 1, downloadPath: "/messages/m1/attachment/at1")
        let download = try await sut.downloadAttachment(attachment, messageId: "m1", accountId: "acct")
        // Stays inside its own folder directly under the temp directory.
        let folder = download.fileURL.deletingLastPathComponent()
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL,
                       URL.temporaryDirectory.standardizedFileURL)
        XCTAssertEqual(download.fileURL.lastPathComponent, "escape.txt")
        download.cleanupTemporaryFile()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testDownloadAttachment_sameFileNameDoesNotCollide() async throws {
        let sut = makeSUT()
        try await addAccount("acct")
        let attachment = AttachmentInfo(id: "at1", filename: "a.txt", contentType: "text/plain",
                                        size: 1, downloadPath: "/messages/m1/attachment/at1")
        let first = try await sut.downloadAttachment(attachment, messageId: "m1", accountId: "acct")
        let second = try await sut.downloadAttachment(attachment, messageId: "m1", accountId: "acct")
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        first.cleanupTemporaryFile()
        second.cleanupTemporaryFile()
    }

    // MARK: - addAddress

    func testAddAddress_delegatesToService() async {
        let sut = makeSUT()
        let account: AccountDTO = FakeMailTM.decode(FakeMailTM.account("acct"))
        await sut.addAddress(account: account, token: "tok", password: "pass", name: "Test", folder: nil)
        XCTAssertEqual(addressService.addAddressCallCount, 1)
    }

    // MARK: - loginAndSave V1

    func testLoginAndSaveV1_success_delegatesToService() async {
        addressService.loginAndSaveV1Result = (true, "Success")
        let sut = makeSUT()
        let v1 = makeV1ExportAddress()
        let (success, _) = await sut.loginAndSave(v1Address: v1)
        XCTAssertTrue(success)
        XCTAssertEqual(addressService.loginAndSaveV1CallCount, 1)
    }

    func testLoginAndSaveV1_failure_returnsFailure() async {
        addressService.loginAndSaveV1Result = (false, "Auth failed")
        let sut = makeSUT()
        let (success, message) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertFalse(success)
        XCTAssertEqual(message, "Auth failed")
    }

    // MARK: - loginAndSave V2

    func testLoginAndSaveV2_success_delegatesToService() async {
        addressService.loginAndSaveV2Result = (true, "Success")
        let sut = makeSUT()
        let (success, _) = await sut.loginAndSave(v2Address: makeV2ExportAddress())
        XCTAssertTrue(success)
        XCTAssertEqual(addressService.loginAndSaveV2CallCount, 1)
    }

    // MARK: - deleteAddress

    func testDeleteAddress_delegatesToService() async {
        let sut = makeSUT()
        let addr = makeAddress(id: "del-addr")
        await sut.deleteAddress(addr)
        XCTAssertEqual(addressService.deleteAddressCallCount, 1)
    }

    // MARK: - deleteAddressFromServer

    func testDeleteAddressFromServer_delegatesToService() async {
        let sut = makeSUT()
        await sut.deleteAddressFromServer(makeAddress())
        XCTAssertEqual(addressService.deleteAddressFromServerCallCount, 1)
    }

    func testDeleteAddressFromServer_failure_returnsErrorAndKeepsSelection() async throws {
        let sut = makeSUT()
        sut.selectedMessage = try await addMessage()
        addressService.deleteAddressFromServerResult = "Server error"
        let result = await sut.deleteAddressFromServer(makeAddress(id: "acct"))
        XCTAssertEqual(result, "Server error")
        XCTAssertNotNil(sut.selectedMessage)
    }

    func testDeleteAddressFromServer_success_clearsSelectionOfThatAddress() async throws {
        let sut = makeSUT()
        sut.selectedMessage = try await addMessage()
        let result = await sut.deleteAddressFromServer(makeAddress(id: "acct"))
        XCTAssertNil(result)
        XCTAssertNil(sut.selectedMessage)
    }

    func testDeleteAddressFromServer_success_keepsSelectionOfOtherAddresses() async throws {
        let sut = makeSUT()
        sut.selectedMessage = try await addMessage()
        _ = await sut.deleteAddressFromServer(makeAddress(id: "someone-else"))
        XCTAssertNotNil(sut.selectedMessage)
    }

    // MARK: - Error state

    func testShowAndClearError() {
        let sut = makeSUT()
        sut.show(error: "Boom")
        XCTAssertTrue(sut.showError)
        XCTAssertEqual(sut.errorMessage, "Boom")
        sut.clearError()
        XCTAssertFalse(sut.showError)
        XCTAssertNil(sut.errorMessage)
    }

    // MARK: - permanentlyDelete

    func testPermanentlyDelete_delegatesToService() async {
        let sut = makeSUT()
        await sut.permanentlyDelete(makeAddress())
        XCTAssertEqual(addressService.permanentlyDeleteCallCount, 1)
    }

    // MARK: - toggleArchiveStatus

    func testToggleArchiveStatus_delegatesToService() async {
        let sut = makeSUT()
        await sut.toggleArchiveStatus(makeAddress())
        XCTAssertEqual(addressService.toggleArchiveCallCount, 1)
    }

    // MARK: - isAddressUnique

    func testIsAddressUnique_delegatesToService() {
        addressService.isAddressUniqueResult = (false, true)
        let sut = makeSUT()
        let (isUnique, isArchived) = sut.isAddressUnique(email: "test@test.io")
        XCTAssertFalse(isUnique)
        XCTAssertTrue(isArchived)
        XCTAssertEqual(addressService.lastUniqueCheckEmail, "test@test.io")
    }

    // MARK: - show / clearError

    func testShowError_setsMessageAndFlag() {
        let sut = makeSUT()
        sut.show(error: "Something went wrong")
        XCTAssertEqual(sut.errorMessage, "Something went wrong")
        XCTAssertTrue(sut.showError)
    }

    func testClearError_resetsMessageAndFlag() {
        let sut = makeSUT()
        sut.show(error: "err")
        sut.clearError()
        XCTAssertNil(sut.errorMessage)
        XCTAssertFalse(sut.showError)
    }

    // MARK: - updateMessageSelection

    func testUpdateMessageSelection_withMessage_setsAddressAndMessage() async throws {
        let sut = makeSUT()
        let message = try await addMessage()
        environment.container.mainContext.insert(makeAddress(id: "acct"))
        await sut.updateMessageSelection(message: message)
        XCTAssertEqual(sut.selectedAddress?.id, "acct")
        XCTAssertEqual(sut.selectedMessage?.remoteId, "m1")
    }

    func testUpdateMessageSelection_nilMessage_noChange() async {
        let sut = makeSUT()
        await sut.updateMessageSelection(message: nil)
        XCTAssertNil(sut.selectedAddress)
    }
}

// MARK: - Private fixture helpers

private extension AddressStoreTests {
    func addAccount(_ id: String) async throws {
        await environment.credentials.upsert(
            AccountCredentials(accountId: id, address: "\(id)@test.io", password: "p", token: "tok"))
    }

    /// One unread message, returned as the views would see it.
    func addMessage() async throws -> Message {
        try await addAccount("acct")
        _ = try await environment.writer.upsertHeaders(
            [FakeMailTM.decode(FakeMailTM.summary("m1"))], addressId: "acct")
        return try XCTUnwrap(environment.container.mainContext.fetch(FetchDescriptor<Message>()).first)
    }

    /// Read through a new context, so it reflects what was saved.
    func storedMessages() -> [Message] {
        (try? ModelContext(environment.container).fetch(FetchDescriptor<Message>())) ?? []
    }

    func makeV1ExportAddress() -> ExportVersionOneAddress {
        let account = ExportedAccountVOne(
            id: "v1-id", address: "v1@test.io", quota: 0, used: 0,
            isDisabled: false, isDeleted: false,
            createdAt: "2024-01-01T00:00:00+00:00",
            updatedAt: "2024-01-01T00:00:00+00:00"
        )
        return ExportVersionOneAddress(
            addressName: "V1",
            authenticatedUser: AuthenticatedUser(account: account, password: "p", token: "t"),
            password: "p"
        )
    }

    func makeV2ExportAddress() -> ExportVersionTwoAddress {
        ExportVersionTwoAddress(
            addressName: "V2", id: "v2-id", email: "v2@test.io",
            password: "p", archived: "No", createdAt: "2024-01-01T00:00:00Z"
        )
    }
}
