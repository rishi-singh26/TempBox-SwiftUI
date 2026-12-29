//
//  AddressServiceTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class AddressServiceTests: XCTestCase {

    private var repo: MockAddressRepository!
    private var server: FakeMailTM!
    private var container: ModelContainer!
    private var credentials: CredentialStore!
    private var writer: MailboxWriter!
    private var sut: AddressService!

    override func setUp() async throws {
        try await super.setUp()
        repo = MockAddressRepository()
        server = FakeMailTM()
        container = try makeTestModelContainer()
        credentials = CredentialStore { _, _ in }
        writer = MailboxWriter(modelContainer: container)
        let client = MailTMClient(session: server.makeSession(),
                                  limiter: RateLimiter(requestsPerSecond: 1000), credentials: credentials)
        sut = AddressService(repository: repo, client: client, credentials: credentials, writer: writer)
    }

    override func tearDown() async throws {
        sut = nil
        server = nil
        repo = nil
        try await super.tearDown()
    }

    // MARK: - fetchAll

    func testFetchAll_delegatesToRepository() {
        let addr = makeAddress(id: "a1")
        repo.storedAddresses = [addr]
        let result = sut.fetchAll()
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.id, "a1")
    }

    func testFetchAll_emptyRepository_returnsEmpty() {
        XCTAssertTrue(sut.fetchAll().isEmpty)
    }

    // MARK: - isAddressUnique

    func testIsAddressUnique_noMatch_isUniqueTrue() {
        repo.storedAddresses = [makeAddress(id: "x", address: "other@test.io")]
        let (isUnique, isArchived) = sut.isAddressUnique(email: "new@test.io")
        XCTAssertTrue(isUnique)
        XCTAssertFalse(isArchived)
    }

    func testIsAddressUnique_matchExists_notArchived_isUniqueFalse() {
        repo.storedAddresses = [makeAddress(id: "x", address: "taken@test.io", isArchived: false)]
        let (isUnique, isArchived) = sut.isAddressUnique(email: "taken@test.io")
        XCTAssertFalse(isUnique)
        XCTAssertFalse(isArchived)
    }

    func testIsAddressUnique_matchExistsAndArchived_returnsArchivedTrue() {
        repo.storedAddresses = [makeAddress(id: "x", address: "arch@test.io", isArchived: true)]
        let (isUnique, isArchived) = sut.isAddressUnique(email: "arch@test.io")
        XCTAssertFalse(isUnique)
        XCTAssertTrue(isArchived)
    }

    // MARK: - addAddress

    func testAddAddress_insertsAndSaves() async {
        let account = sampleAccount(id: "new-acct")
        await sut.addAddress(account: account, token: "tok", password: "pass", name: "Alice", folder: nil)
        XCTAssertEqual(repo.insertedAddresses.count, 1)
        XCTAssertGreaterThanOrEqual(repo.saveCallCount, 1)
    }

    func testAddAddress_withName_setsName() async {
        let account = sampleAccount(id: "na-1")
        await sut.addAddress(account: account, token: "tok", password: "pass", name: "Bob", folder: nil)
        XCTAssertEqual(repo.insertedAddresses.first?.name, "Bob")
    }

    func testAddAddress_emptyName_setsNameNil() async {
        let account = sampleAccount(id: "na-2")
        await sut.addAddress(account: account, token: "tok", password: "pass", name: "  ", folder: nil)
        XCTAssertNil(repo.insertedAddresses.first?.name)
    }

    func testAddAddress_setsTokenAndPassword() async {
        let account = sampleAccount(id: "na-3")
        await sut.addAddress(account: account, token: "myToken", password: "myPass", name: "", folder: nil)
        XCTAssertEqual(repo.insertedAddresses.first?.token, "myToken")
        XCTAssertEqual(repo.insertedAddresses.first?.password, "myPass")
    }

    // MARK: - loginAndSave (V1)

    func testLoginAndSaveV1_success_insertsAddressWithFreshToken() async {
        server.token = "fresh-tok"
        let (success, message) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertTrue(success)
        XCTAssertEqual(message, "Success")
        XCTAssertEqual(repo.insertedAddresses.first?.token, "fresh-tok")
    }

    func testLoginAndSaveV1_error_returnsFalse() async {
        server.statusOverride = { _, _ in 401 }
        let (success, message) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertFalse(success)
        XCTAssertFalse(message.isEmpty)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    // MARK: - loginAndSave (V2)

    func testLoginAndSaveV2_success_usesAccountDetails() async {
        let (success, message) = await sut.loginAndSave(v2Address: makeV2ExportAddress())
        XCTAssertTrue(success)
        XCTAssertEqual(message, "Success")
        XCTAssertEqual(repo.insertedAddresses.first?.used, 7)
        XCTAssertEqual(server.log, ["POST /token", "GET /accounts/acct"])
    }

    func testLoginAndSaveV2_accountFailure_doesNotInsert() async {
        server.statusOverride = { line, _ in line.hasPrefix("GET /accounts") ? 404 : nil }
        let (success, _) = await sut.loginAndSave(v2Address: makeV2ExportAddress())
        XCTAssertFalse(success)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    func testLoginAndSaveV2_archived_setsArchivedFlag() async {
        _ = await sut.loginAndSave(v2Address: makeV2ExportAddress(archived: "Yes"))
        XCTAssertTrue(repo.insertedAddresses.first?.isArchived ?? false)
    }

    // MARK: - Import: duplicates and server ids

    func testLoginAndSaveV1_duplicateId_isRejectedWithoutNetworkCall() async {
        repo.storedAddresses = [makeAddress(id: "v1-acct")]
        let (success, message) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertFalse(success)
        XCTAssertEqual(message, "This address already exists.")
        XCTAssertTrue(server.log.isEmpty)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    func testLoginAndSaveV1_duplicateEmail_isRejected() async {
        repo.storedAddresses = [makeAddress(id: "other-id", address: "v1@test.io")]
        let (success, _) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertFalse(success)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    func testLoginAndSaveV1_duplicateOfArchivedAddress_isRejected() async {
        repo.storedAddresses = [makeAddress(id: "v1-acct", isArchived: true)]
        let (success, _) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertFalse(success)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    func testLoginAndSaveV1_unrelatedExistingAddress_doesNotBlock() async {
        repo.storedAddresses = [makeAddress(id: "someone-else", address: "else@test.io")]
        let (success, _) = await sut.loginAndSave(v1Address: makeV1ExportAddress())
        XCTAssertTrue(success)
        XCTAssertEqual(repo.insertedAddresses.count, 1)
    }

    func testLoginAndSaveV1_usesTheServersAccountId() async {
        _ = await sut.loginAndSave(v1Address: makeV1ExportAddress(id: "id-from-file"))
        XCTAssertEqual(repo.insertedAddresses.first?.id, "acct")    // FakeMailTM's /token answers with "acct"
    }

    func testLoginAndSaveV2_duplicateId_isRejectedWithoutNetworkCall() async {
        repo.storedAddresses = [makeAddress(id: "v2-addr")]
        let (success, message) = await sut.loginAndSave(v2Address: makeV2ExportAddress())
        XCTAssertFalse(success)
        XCTAssertEqual(message, "This address already exists.")
        XCTAssertTrue(server.log.isEmpty)
    }

    func testLoginAndSaveV2_duplicateEmailOfArchivedAddress_isRejected() async {
        repo.storedAddresses = [makeAddress(id: "x", address: "v2@test.io", isArchived: true)]
        let (success, _) = await sut.loginAndSave(v2Address: makeV2ExportAddress())
        XCTAssertFalse(success)
        XCTAssertTrue(repo.insertedAddresses.isEmpty)
    }

    func testLoginAndSaveV2_usesTheServersAccountId() async {
        _ = await sut.loginAndSave(v2Address: makeV2ExportAddress(id: "id-from-file"))
        XCTAssertEqual(repo.insertedAddresses.first?.id, "acct")
    }

    // MARK: - loginAndRestore

    func testLoginAndRestore_success_updatesTokenAndTogglesArchive() async {
        server.token = "restored-tok"
        let addr = makeAddress(id: "restore-me", isArchived: true)
        let (success, _) = await sut.loginAndRestore(addr)
        XCTAssertTrue(success)
        XCTAssertEqual(addr.token, "restored-tok")
        XCTAssertFalse(addr.isArchived)
    }

    func testLoginAndRestore_failure_staysArchived() async {
        server.statusOverride = { _, _ in 401 }
        let addr = makeAddress(id: "no-restore", isArchived: true)
        let (success, _) = await sut.loginAndRestore(addr)
        XCTAssertFalse(success)
        XCTAssertTrue(addr.isArchived)
    }

    // MARK: - registerRandom

    func testRegisterRandom_createsAccountAndSignsIn() async throws {
        let (account, token, password) = try await sut.registerRandom()
        XCTAssertEqual(account.id, "acct")
        XCTAssertEqual(token, "tok")
        XCTAssertEqual(password.count, 12)
        XCTAssertEqual(server.count("POST /accounts"), 1)
    }

    func testRegisterRandom_noDomains_throwsWithoutCreatingAccount() async {
        server.hasDomains = false
        do {
            _ = try await sut.registerRandom()
            XCTFail("Expected noDomains")
        } catch {
            XCTAssertEqual(error as? MailTMError, .noDomains)
        }
        XCTAssertEqual(server.count("POST /accounts"), 0)
    }

    // MARK: - updateAddress

    func testUpdateAddress_callsSave() {
        let addr = makeAddress()
        let before = addr.updatedAt
        sut.updateAddress(addr)
        XCTAssertGreaterThanOrEqual(repo.saveCallCount, 1)
        XCTAssertGreaterThanOrEqual(addr.updatedAt, before)
    }

    // MARK: - toggleArchiveStatus

    func testToggleArchiveStatus_trueToFalse() async {
        let addr = makeAddress(isArchived: true)
        await sut.toggleArchiveStatus(addr)
        XCTAssertFalse(addr.isArchived)
        XCTAssertNil(addr.folder)
        XCTAssertGreaterThanOrEqual(repo.saveCallCount, 1)
    }

    func testToggleArchiveStatus_falseToTrue() async {
        let addr = makeAddress(isArchived: false)
        await sut.toggleArchiveStatus(addr)
        XCTAssertTrue(addr.isArchived)
    }

    // MARK: - deleteAddress (soft delete)

    func testDeleteAddress_setsIsDeletedAndSaves() {
        let addr = makeAddress()
        sut.deleteAddress(addr)
        XCTAssertTrue(addr.isDeleted)
        XCTAssertGreaterThanOrEqual(repo.saveCallCount, 1)
    }

    // MARK: - deleteAddressFromServer

    func testDeleteAddressFromServer_deletesAccountThenLocal() async {
        let addr = makeAddress(id: "srv-del", token: "tok")
        await sut.deleteAddressFromServer(addr)
        XCTAssertEqual(server.count("DELETE /accounts/srv-del"), 1)
        XCTAssertTrue(repo.deletedAddresses.contains { $0.id == "srv-del" })
    }

    func testDeleteAddressFromServer_serverError_keepsAddressAndReturnsError() async {
        server.statusOverride = { _, _ in 500 }
        let error = await sut.deleteAddressFromServer(makeAddress(id: "srv-err", token: "tok"))
        XCTAssertNotNil(error)
        XCTAssertFalse(repo.deletedAddresses.contains { $0.id == "srv-err" })
    }

    func testDeleteAddressFromServer_notFound_deletesLocally() async {
        server.statusOverride = { _, _ in 404 }
        let error = await sut.deleteAddressFromServer(makeAddress(id: "srv-404", token: "tok"))
        XCTAssertNil(error)
        XCTAssertTrue(repo.deletedAddresses.contains { $0.id == "srv-404" })
    }

    func testDeleteAddressFromServer_serverError_keepsCredentialsForRetry() async {
        server.statusOverride = { line, _ in line.hasPrefix("DELETE") ? 500 : nil }
        _ = await sut.deleteAddressFromServer(makeAddress(id: "keep-creds", token: "tok"))
        let creds = await credentials.credentials(for: "keep-creds")
        XCTAssertNotNil(creds)
        XCTAssertTrue(repo.deletedAddresses.isEmpty)
    }

    func testDeleteAddressFromServer_rateLimited_keepsAddress() async {
        server.statusOverride = { line, _ in line.hasPrefix("DELETE") ? 429 : nil }
        let error = await sut.deleteAddressFromServer(makeAddress(id: "limited", token: "tok"))
        XCTAssertNotNil(error)
        XCTAssertTrue(repo.deletedAddresses.isEmpty)
    }

    func testDeleteAddressFromServer_credentialsRejected_deletesLocally() async {
        server.statusOverride = { line, _ in line.hasPrefix("DELETE") ? 401 : nil }
        let error = await sut.deleteAddressFromServer(makeAddress(id: "bad-creds", token: "tok"))
        XCTAssertNil(error)
        XCTAssertTrue(repo.deletedAddresses.contains { $0.id == "bad-creds" })
    }

    func testDeleteAddressFromServer_success_returnsNilAndForgetsCredentials() async {
        let error = await sut.deleteAddressFromServer(makeAddress(id: "gone", token: "tok"))
        XCTAssertNil(error)
        let forgotten = await waitUntil { await self.credentials.credentials(for: "gone") == nil }
        XCTAssertTrue(forgotten)
    }

    func testDeleteAddressFromServer_noToken_skipsNetwork() async {
        let addr = makeAddress(id: "no-tok")
        addr.token = nil
        await sut.deleteAddressFromServer(addr)
        XCTAssertEqual(server.count("DELETE"), 0)
        XCTAssertTrue(repo.deletedAddresses.contains { $0.id == "no-tok" })
    }

    // MARK: - permanentlyDelete

    func testPermanentlyDelete_callsRepositoryDeleteAndSave() {
        let addr = makeAddress(id: "perm-del")
        repo.storedAddresses = [addr]
        sut.permanentlyDelete(addr)
        XCTAssertTrue(repo.deletedAddresses.contains(where: { $0.id == "perm-del" }))
        XCTAssertGreaterThanOrEqual(repo.saveCallCount, 1)
    }

    func testPermanentlyDelete_dropsCachedMailAndCredentials() async throws {
        _ = try await writer.upsertHeaders([FakeMailTM.decode(FakeMailTM.summary("m1"))], addressId: "gone")
        await credentials.upsert(AccountCredentials(accountId: "gone", address: "g@test.io", password: "p", token: "t"))
        sut.permanentlyDelete(makeAddress(id: "gone"))

        let cleared = await waitUntil {
            let creds = await self.credentials.credentials(for: "gone")
            let count = try? ModelContext(self.container).fetchCount(FetchDescriptor<Message>())
            return creds == nil && count == 0
        }
        XCTAssertTrue(cleared)
    }
}

// MARK: - Private fixture helpers

private extension AddressServiceTests {
    func sampleAccount(id: String) -> AccountDTO {
        FakeMailTM.decode(FakeMailTM.account(id))
    }

    func makeV1ExportAddress(
        id: String = "v1-acct",
        address: String = "v1@test.io",
        password: String = "v1pass"
    ) -> ExportVersionOneAddress {
        let account = ExportedAccountVOne(
            id: id,
            address: address,
            quota: 40_000_000,
            used: 0,
            isDisabled: false,
            isDeleted: false,
            createdAt: "2024-01-01T00:00:00+00:00",
            updatedAt: "2024-01-01T00:00:00+00:00"
        )
        let user = AuthenticatedUser(account: account, password: password, token: "old-tok")
        return ExportVersionOneAddress(addressName: "V1 User", authenticatedUser: user, password: password)
    }

    func makeV2ExportAddress(
        id: String = "v2-addr",
        email: String = "v2@test.io",
        password: String = "v2pass",
        archived: String = "No"
    ) -> ExportVersionTwoAddress {
        ExportVersionTwoAddress(
            addressName: "V2 User",
            id: id,
            email: email,
            password: password,
            archived: archived,
            createdAt: "2024-01-01T00:00:00Z"
        )
    }
}
