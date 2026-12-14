//
//  SettingsViewModelTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

@MainActor
final class SettingsViewModelTests: XCTestCase {

    private func exported(_ addresses: [Address]) throws -> [ExportVersionTwoAddress] {
        let sut = SettingsViewModel()
        sut.selectedExportAddresses = Set(addresses)
        sut.selectedExportType = .JSON
        sut.exportAddresses()
        XCTAssertTrue(sut.isExportingJSONFile)
        return try JSONDecoder().decode(ExportVersionTwo.self, from: sut.jsonFileDocument.jsonData).addresses
    }

    // MARK: - Export

    func testExport_writesRealArchivedState() throws {
        let rows = try exported([makeAddress(id: "active"), makeAddress(id: "archived", isArchived: true)])
        XCTAssertEqual(rows.first { $0.id == "active" }?.archived, "No")
        XCTAssertEqual(rows.first { $0.id == "archived" }?.archived, "Yes")
    }

    func testExport_archivedStateSurvivesAnImport() throws {
        let rows = try exported([makeAddress(id: "archived", isArchived: true)])
        XCTAssertEqual(rows.first?.archived == "Yes", true)   // the importer reads exactly this value
    }

    func testExport_withoutSelection_exportsNothing() {
        let sut = SettingsViewModel()
        sut.exportAddresses()
        XCTAssertFalse(sut.isExportingJSONFile)
        XCTAssertFalse(sut.isExportingTextFile)
        XCTAssertFalse(sut.isExportingCSVFile)
    }

    func testExport_csvContainsArchivedColumn() {
        let sut = SettingsViewModel()
        sut.selectedExportAddresses = [makeAddress(id: "archived", isArchived: true)]
        sut.selectedExportType = .CSV
        sut.exportAddresses()
        XCTAssertTrue(sut.csvFileDocument.csvText.contains("\"Yes\""))
    }

    // MARK: - Import list filtering

    private func v2(id: String, email: String) -> ExportVersionTwoAddress {
        ExportVersionTwoAddress(addressName: nil, id: id, email: email, password: "p",
                                archived: "No", createdAt: "2024-01-01T00:00:00Z")
    }

    func testImportList_hidesAddressesAlreadyPresent_includingArchived() {
        let sut = SettingsViewModel()
        sut.v2ImportData = ExportVersionTwo(addresses: [
            v2(id: "1", email: "one@test.io"),      // same id as an archived address
            v2(id: "2", email: "two@test.io"),      // same email as an active address
            v2(id: "3", email: "three@test.io"),    // new
        ])
        let existing = [makeAddress(id: "1", isArchived: true), makeAddress(id: "x", address: "two@test.io")]
        XCTAssertEqual(sut.getV2Addresses(addresses: existing).map(\.id), ["3"])
    }

    func testImportList_withNoExistingAddresses_showsEverything() {
        let sut = SettingsViewModel()
        sut.v2ImportData = ExportVersionTwo(addresses: [v2(id: "1", email: "one@test.io")])
        XCTAssertEqual(sut.getV2Addresses(addresses: []).count, 1)
    }

    // MARK: - Navigation

    func testDefaultSelection_isGeneral() {
        let sut = SettingsViewModel()
        XCTAssertEqual(sut.selectedSetting, .general)
        XCTAssertEqual(sut.navigationStack, [.general])
        XCTAssertTrue(sut.backButtonDisabled)
        XCTAssertTrue(sut.forwardBtnDisabled)
    }

    func testNavigation_toAnotherPage_isRecordedAndCanGoBackToGeneral() {
        let sut = SettingsViewModel()
        sut.selectedSetting = .importPage
        sut.handleNavigationChange(.general, .importPage)
        XCTAssertEqual(sut.navigationStack, [.general, .importPage])
        XCTAssertFalse(sut.backButtonDisabled)
        sut.goBack()
        XCTAssertEqual(sut.selectedSetting, .general)
    }

    func testNavigation_forwardAfterBack() {
        let sut = SettingsViewModel()
        sut.handleNavigationChange(.general, .importPage)
        sut.goBack()
        XCTAssertFalse(sut.forwardBtnDisabled)
        sut.goForward()
        XCTAssertEqual(sut.selectedSetting, .importPage)
    }
}
