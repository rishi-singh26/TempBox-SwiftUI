//
//  ImportExportRobustnessTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

@MainActor
final class ImportExportRobustnessTests: XCTestCase {

    private func v2Entry(id: String = "a1", email: String = "a@test.io", password: String = "pw",
                         archived: String = "No") -> String {
        """
        {"addressName":"N","id":"\(id)","email":"\(email)","password":"\(password)","archived":"\(archived)","createdAt":"2024-01-01T00:00:00Z"}
        """
    }

    private func v2File(_ entries: [String]) -> String {
        "{\"version\":\"2.0.0\",\"exportDate\":\"2024-01-01T00:00:00Z\",\"addresses\":[\(entries.joined(separator: ","))]}"
    }

    // MARK: - Decoding

    func testBase64WithTrailingNewline_decodes() {
        let b64 = Data(v2File([v2Entry()]).utf8).base64EncodedString() + "\n"
        let (_, v2, message) = ImportExportService.decodeDataForImport(from: b64)
        XCTAssertEqual(v2?.addresses.count, 1, message)
    }

    func testBase64WithLineWrapsAndBOM_decodes() {
        let b64 = Data(v2File([v2Entry()]).utf8).base64EncodedString(options: .lineLength64Characters)
        let (_, v2, message) = ImportExportService.decodeDataForImport(from: "\u{FEFF}" + b64)
        XCTAssertEqual(v2?.addresses.count, 1, message)
    }

    func testPlainJSONWithBOM_decodes() {
        let (_, v2, message) = ImportExportService.decodeDataForImport(from: "\u{FEFF}\n" + v2File([v2Entry()]) + "\n")
        XCTAssertEqual(v2?.addresses.count, 1, message)
    }

    func testMalformedEntriesAreSkipped_restImported() {
        let file = v2File([
            v2Entry(id: "ok", email: "ok@test.io"),
            "{\"id\":\"broken\"}",                          // missing fields
            v2Entry(id: "noemail", email: "not-an-email"),  // invalid email
            v2Entry(id: "nopw", email: "nopw@test.io", password: ""),
            v2Entry(id: "ok", email: "dupid@test.io"),      // duplicate id
            v2Entry(id: "dupmail", email: "OK@test.io"),    // duplicate email, different case
        ])
        let (_, v2, _) = ImportExportService.decodeDataForImport(from: file)
        XCTAssertEqual(v2?.addresses.map(\.id), ["ok"])
        XCTAssertEqual(v2?.skippedCount, 5)
    }

    func testAllEntriesInvalid_returnsError() {
        let (v1, v2, message) = ImportExportService.decodeDataForImport(from: v2File(["{\"id\":\"x\"}"]))
        XCTAssertNil(v1)
        XCTAssertNil(v2)
        XCTAssertTrue(message.contains("No valid addresses"), message)
    }

    func testArchivedFlag_isCaseInsensitive() {
        XCTAssertTrue(ExportVersionTwoAddress(addressName: nil, id: "1", email: "a@b.c", password: "p",
                                              archived: "yes", createdAt: "").isArchived)
        XCTAssertFalse(ExportVersionTwoAddress(addressName: nil, id: "1", email: "a@b.c", password: "p",
                                               archived: "No", createdAt: "").isArchived)
    }

    // MARK: - CSV

    func testCSV_roundTrip_preservesTrickyValues() throws {
        let tricky = [
            ExportVersionTwoAddress(addressName: "Name, with \"quotes\"", id: "1", email: "a@test.io",
                                    password: "=SUM(1,2)\nline2", archived: "Yes", createdAt: "2024-01-01T00:00:00Z"),
            ExportVersionTwoAddress(addressName: nil, id: "2", email: "b@test.io",
                                    password: "'+quoted", archived: "No", createdAt: "2024-01-01T00:00:00Z"),
            ExportVersionTwoAddress(addressName: nil, id: "3", email: "c@test.io",
                                    password: "@x", archived: "No", createdAt: "2024-01-01T00:00:00Z"),
        ]
        let csv = ExportVersionTwo(addresses: tricky).toCSV()
        let (_, v2, message) = ImportExportService.decodeDataForImport(from: csv)
        let result = try XCTUnwrap(v2, message)
        XCTAssertEqual(result.addresses, tricky)
    }

    func testCSV_export_neutralizesFormulas() {
        let csv = ExportVersionTwo(addresses: [
            ExportVersionTwoAddress(addressName: "=cmd", id: "1", email: "a@test.io", password: "-1",
                                    archived: "No", createdAt: "x")
        ]).toCSV()
        XCTAssertTrue(csv.contains("\"'=cmd\""))
        XCTAssertTrue(csv.contains("\"'-1\""))
    }

    func testCSV_crlfLineEndings_parse() {
        let csv = "Address Name,Email,Password,Archived,Created At,ID\r\n\"\",a@test.io,pw,No,2024-01-01T00:00:00Z,1\r\n"
        let (_, v2, message) = ImportExportService.decodeDataForImport(from: csv)
        XCTAssertEqual(v2?.addresses.first?.email, "a@test.io", message)
    }

    func testCSV_wrongHeader_isRejected() {
        let (_, v2, _) = ImportExportService.decodeDataForImport(from: "Address Name,Foo\n1,2\n")
        XCTAssertNil(v2)
    }

    // MARK: - Service: races and archived

    private func makeSUT() throws -> (AddressService, MockAddressRepository, FakeMailTM) {
        let repo = MockAddressRepository()
        let server = FakeMailTM()
        let credentials = CredentialStore { _, _ in }
        let writer = MailboxWriter(modelContainer: try makeTestModelContainer())
        let client = MailTMClient(session: server.makeSession(),
                                  limiter: RateLimiter(requestsPerSecond: 1000), credentials: credentials)
        return (AddressService(repository: repo, client: client, credentials: credentials, writer: writer), repo, server)
    }

    private func v2Address(id: String, email: String, archived: String = "No") -> ExportVersionTwoAddress {
        ExportVersionTwoAddress(addressName: nil, id: id, email: email, password: "pw",
                                archived: archived, createdAt: "2024-01-01T00:00:00Z")
    }

    func testConcurrentImportOfSameAddress_insertsOnce() async throws {
        let (sut, repo, _) = try makeSUT()
        async let first = sut.loginAndSave(v2Address: v2Address(id: "a", email: "same@test.io"))
        async let second = sut.loginAndSave(v2Address: v2Address(id: "b", email: "SAME@test.io"))
        let results = await [first, second]
        XCTAssertEqual(results.filter(\.0).count, 1)
        XCTAssertEqual(repo.insertedAddresses.count, 1)
    }

    func testArchivedImport_savesWithoutLogin() async throws {
        let (sut, repo, server) = try makeSUT()
        server.statusOverride = { _, _ in 401 }     // the server would reject any login
        let (success, _) = await sut.loginAndSave(v2Address: v2Address(id: "a", email: "old@test.io", archived: "Yes"))
        XCTAssertTrue(success)
        XCTAssertTrue(server.log.isEmpty)
        XCTAssertEqual(repo.insertedAddresses.first?.isArchived, true)
        XCTAssertEqual(repo.insertedAddresses.first?.id, "a")
    }

    func testV1Import_registersCredentialsAndFreshQuota() async throws {
        let (sut, repo, server) = try makeSUT()
        let account = ExportedAccountVOne(id: "v1", address: "v1@test.io", quota: 1, used: 0, isDisabled: false,
                                          isDeleted: false, createdAt: "2024-01-01T00:00:00+00:00",
                                          updatedAt: "2024-01-01T00:00:00+00:00")
        let v1 = ExportVersionOneAddress(addressName: "", authenticatedUser:
            AuthenticatedUser(account: account, password: "pw", token: "old"), password: "pw")
        let (success, message) = await sut.loginAndSave(v1Address: v1)
        XCTAssertTrue(success, message)
        XCTAssertEqual(server.log, ["POST /token", "GET /accounts/acct"])
        XCTAssertNil(repo.insertedAddresses.first?.name)
    }

    // MARK: - Export view model

    func testCancelledExport_keepsSelection() {
        let sut = SettingsViewModel()
        sut.selectedExportAddresses = [Address(id: "1", name: nil, address: "a@test.io", quota: 0, used: 0,
                                               createdAt: .now, updatedAt: .now, token: "", password: "p")]
        sut.handleExport(.failure(CocoaError(.userCancelled)))
        XCTAssertFalse(sut.showErrorAlert)
        XCTAssertEqual(sut.selectedExportAddresses.count, 1)
    }
}
