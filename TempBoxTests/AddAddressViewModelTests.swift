//
//  AddAddressViewModelTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class AddAddressViewModelTests: XCTestCase {

    private var addressService: MockAddressService!
    private var environment: AppEnvironment!
    private var store: AddressStore!

    override func setUp() async throws {
        try await super.setUp()
        addressService = MockAddressService()
        environment = AppEnvironment(container: try makeTestModelContainer(), session: FakeMailTM().makeSession())
        store = AddressStore(environment: environment, addressService: addressService,
                             networkMonitor: NetworkMonitor(fixedIsConnected: true))
    }

    override func tearDown() async throws {
        store = nil
        environment = nil
        addressService = nil
        try await super.tearDown()
    }

    private func domain(_ id: String, isActive: Bool = true, isPrivate: Bool = false) -> DomainDTO {
        DomainDTO(id: id, domain: "\(id).io", isActive: isActive, isPrivate: isPrivate)
    }

    func testLoadDomains_emptyList_showsBannerAndBlocksCreateOnly() async {
        let sut = AddAddressViewModel()
        await sut.loadDomains(using: store)

        XCTAssertEqual(sut.domainBannerMessage, MailTMError.noDomains.localizedDescription)
        XCTAssertFalse(sut.canSubmit)
        XCTAssertFalse(sut.isLoadingDomains)

        sut.selectedAuthMode = .login
        XCTAssertNil(sut.domainBannerMessage)
        XCTAssertTrue(sut.canSubmit)
    }

    func testLoadDomains_onlyUnusableDomains_countsAsEmpty() async {
        addressService.fetchDomainsResult = .success([domain("off", isActive: false),
                                                      domain("private", isPrivate: true)])
        let sut = AddAddressViewModel()
        await sut.loadDomains(using: store)

        XCTAssertTrue(sut.domains.isEmpty)
        XCTAssertNotNil(sut.domainsError)
        XCTAssertFalse(sut.canSubmit)
    }

    func testLoadDomains_failure_showsBannerNotAlert() async {
        addressService.fetchDomainsResult = .failure(MailTMError.http(500))
        let sut = AddAddressViewModel()
        await sut.loadDomains(using: store)

        XCTAssertEqual(sut.domainsError, "Couldn't load domains. Server error")
        XCTAssertFalse(sut.showErrorAlert)
        XCTAssertFalse(sut.canSubmit)
    }

    func testLoadDomains_retryAfterFailure_clearsErrorAndSelectsFirstUsable() async {
        addressService.fetchDomainsResult = .failure(MailTMError.http(500))
        let sut = AddAddressViewModel()
        await sut.loadDomains(using: store)

        addressService.fetchDomainsResult = .success([domain("off", isActive: false), domain("a"), domain("b")])
        await sut.loadDomains(using: store)

        XCTAssertNil(sut.domainsError)
        XCTAssertEqual(sut.domains.map(\.id), ["a", "b"])
        XCTAssertEqual(sut.selectedDomain.id, "a")
        XCTAssertTrue(sut.canSubmit)
    }
}
