//
//  IAPManagerTests.swift
//  TempBoxTests
//
//  The StoreKit calls themselves are not exercised; these cover the entitlement bookkeeping.
//

import XCTest
@testable import TempBox

@MainActor
final class IAPManagerTests: XCTestCase {

    private let small = "com.rishi.TempMail.smallTip"
    private let medium = "com.rishi.TempMail.mediumTip"
    private let large = "com.rishi.TempMail.largeTip2"
    private let keys = ["hasTippedSmall", "hasTippedMedium", "hasTippedLarge"]

    override func setUp() async throws {
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() async throws {
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    func testApplyEntitlements_unlocksOnlyEntitledTips() {
        let sut = IAPManager()
        sut.applyEntitlements([small, large])
        XCTAssertTrue(sut.getTipStatus(for: small))
        XCTAssertFalse(sut.getTipStatus(for: medium))
        XCTAssertTrue(sut.getTipStatus(for: large))
        XCTAssertTrue(sut.hasTipped)
    }

    func testApplyEntitlements_revokesTipsThatAreNoLongerEntitled() {
        let sut = IAPManager()
        sut.applyEntitlements([small, medium])
        sut.applyEntitlements([medium])            // small was refunded
        XCTAssertFalse(sut.getTipStatus(for: small))
        XCTAssertTrue(sut.getTipStatus(for: medium))
        XCTAssertTrue(sut.hasTipped)
    }

    func testApplyEntitlements_empty_clearsEverything() {
        let sut = IAPManager()
        sut.applyEntitlements([small, medium, large])
        sut.applyEntitlements([])
        XCTAssertFalse(sut.getTipStatus(for: small))
        XCTAssertFalse(sut.getTipStatus(for: medium))
        XCTAssertFalse(sut.getTipStatus(for: large))
        XCTAssertFalse(sut.hasTipped)
    }

    func testApplyEntitlements_ignoresUnknownProducts() {
        let sut = IAPManager()
        sut.applyEntitlements(["com.example.other"])
        XCTAssertFalse(sut.hasTipped)
    }

    func testUpdateTipStatus_changesOnlyThatTier() {
        let sut = IAPManager()
        sut.applyEntitlements([small, medium])
        sut.updateTipStatus(for: large, status: true)
        sut.updateTipStatus(for: large, status: false)      // e.g. a revoked transaction update
        XCTAssertTrue(sut.getTipStatus(for: small))
        XCTAssertTrue(sut.getTipStatus(for: medium))
        XCTAssertFalse(sut.getTipStatus(for: large))
    }

    func testTipMessages() {
        let sut = IAPManager()
        XCTAssertEqual(sut.getTipMessage(for: small), "Thank You!")
        XCTAssertEqual(sut.getTipMessage(for: medium), "Awesome!")
        XCTAssertEqual(sut.getTipMessage(for: large), "You rock!")
    }
}
