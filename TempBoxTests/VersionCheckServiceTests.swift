//
//  VersionCheckServiceTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

@MainActor
final class VersionCheckServiceTests: XCTestCase {
    private let suiteName = "com.test.VersionCheckServiceTests"
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        MockURLProtocol.requestHandler = nil
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func makeSUT(current: String = "2027.1",
                         os: OperatingSystemVersion = .init(majorVersion: 18, minorVersion: 2, patchVersion: 0)) -> VersionCheckService {
        VersionCheckService(session: MockURLProtocol.makeSession(), defaults: defaults,
                            bundleId: "com.example.app", currentVersion: current, osVersion: os,
                            now: { [unowned self] in self.clock })
    }

    private func stubListing(version: String = "2027.2", minimumOS: String? = "18.0", notes: String? = "Notes") {
        var item: [String: Any] = ["version": version, "trackViewUrl": "https://apps.apple.com/app/id1?mt=8"]
        if let minimumOS { item["minimumOsVersion"] = minimumOS }
        if let notes { item["releaseNotes"] = notes }
        let data = try! JSONSerialization.data(withJSONObject: ["resultCount": 1, "results": [item]])
        MockURLProtocol.stub(statusCode: 200, data: data)
    }

    private func version(_ outcome: VersionCheckService.Outcome) -> String? {
        if case .updateAvailable(let info) = outcome { return info.availableVersion }
        return nil
    }

    func testNewerVersionIsAvailableWithoutOptionalFields() async {
        stubListing(notes: nil)
        let o1 = await makeSUT().check(.automatic)
        XCTAssertEqual(version(o1), "2027.2")
        if case .updateAvailable(let info) = o1 {
            XCTAssertEqual(info.appURL, "https://apps.apple.com/app/id1")
            XCTAssertEqual(info.releaseNotes, "")
        }
    }

    func testSameOrOlderIsUpToDate() async {
        stubListing(version: "2027.1")
        guard case .upToDate = await makeSUT().check(.manual) else { return XCTFail() }
        stubListing(version: "2026.9")
        guard case .upToDate = await makeSUT().check(.manual) else { return XCTFail() }
    }

    func testVersionComparisonIsNumeric() async {
        stubListing(version: "2027.10")
        let o2 = await makeSUT(current: "2027.9").check(.manual)
        XCTAssertEqual(version(o2), "2027.10")
    }

    func testBadResponsesFail() async {
        MockURLProtocol.stub(statusCode: 500, data: Data())
        guard case .failed = await makeSUT().check(.manual) else { return XCTFail("500") }
        MockURLProtocol.stub(statusCode: 200, data: Data("nope".utf8))
        guard case .failed = await makeSUT().check(.manual) else { return XCTFail("garbage") }
        MockURLProtocol.stub(statusCode: 200, data: Data(#"{"resultCount":0,"results":[]}"#.utf8))
        guard case .failed = await makeSUT().check(.manual) else { return XCTFail("empty") }
        MockURLProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
        guard case .failed = await makeSUT().check(.manual) else { return XCTFail("offline") }
        XCTAssertNil(defaults.object(forKey: VersionCheckService.Keys.lastCheck))
    }

    func testAutomaticIsThrottledManualIsNot() async {
        stubListing(version: "2027.1")
        let sut = makeSUT()
        guard case .upToDate = await sut.check(.automatic) else { return XCTFail() }
        guard case .skipped = await sut.check(.automatic) else { return XCTFail("throttled") }
        guard case .upToDate = await sut.check(.manual) else { return XCTFail("manual") }
        clock.addTimeInterval(VersionCheckService.checkInterval + 1)
        guard case .upToDate = await sut.check(.automatic) else { return XCTFail("after interval") }
    }

    func testPromptsOncePerLaunchOnceMarkedPrompted() async {
        stubListing()
        let sut = makeSUT()
        let o3 = await sut.check(.automatic)
        XCTAssertNotNil(version(o3))
        sut.markPrompted()
        clock.addTimeInterval(VersionCheckService.checkInterval + 1)
        guard case .skipped = await sut.check(.automatic) else { return XCTFail() }
        let o4 = await sut.check(.manual)
        XCTAssertNotNil(version(o4))
    }

    func testPromptThatWasNotShownIsOfferedAgain() async {
        stubListing()
        let sut = makeSUT()
        let first = await sut.check(.automatic)
        XCTAssertNotNil(version(first))
        clock.addTimeInterval(VersionCheckService.checkInterval + 1)
        let second = await sut.check(.automatic)
        XCTAssertNotNil(version(second))
    }

    func testMarkPromptedDoesNotAffectManualChecks() async {
        stubListing()
        let sut = makeSUT()
        sut.markPrompted()
        let outcome = await sut.check(.manual)
        XCTAssertNotNil(version(outcome))
    }

    func testSnoozeAppliesToAutomaticOnlyAndExpires() async {
        stubListing()
        let sut = makeSUT()
        sut.snooze(version: "2027.2")
        guard case .skipped = await sut.check(.automatic) else { return XCTFail("snoozed") }
        let o5 = await sut.check(.manual)
        XCTAssertNotNil(version(o5))

        let later = makeSUT()
        clock.addTimeInterval(VersionCheckService.snoozeInterval + 1)
        let o6 = await later.check(.automatic)
        XCTAssertNotNil(version(o6))
    }

    func testSnoozeDoesNotHideNewerVersion() async {
        stubListing(version: "2027.3")
        let sut = makeSUT()
        sut.snooze(version: "2027.2")
        let o7 = await sut.check(.automatic)
        XCTAssertEqual(version(o7), "2027.3")
    }

    func testMinimumOSTooNewIsUpToDate() async {
        stubListing(minimumOS: "19.0")
        guard case .upToDate = await makeSUT().check(.manual) else { return XCTFail() }
    }

    func testIsInstallable() {
        let os = OperatingSystemVersion(majorVersion: 18, minorVersion: 2, patchVersion: 1)
        XCTAssertTrue(VersionCheckService.isInstallable(minimumOS: nil, on: os))
        XCTAssertTrue(VersionCheckService.isInstallable(minimumOS: "18", on: os))
        XCTAssertTrue(VersionCheckService.isInstallable(minimumOS: "18.2.1", on: os))
        XCTAssertTrue(VersionCheckService.isInstallable(minimumOS: "17.9", on: os))
        XCTAssertFalse(VersionCheckService.isInstallable(minimumOS: "18.3", on: os))
        XCTAssertFalse(VersionCheckService.isInstallable(minimumOS: "18.2.2", on: os))
        XCTAssertTrue(VersionCheckService.isInstallable(minimumOS: "x.y", on: os))
    }

    func testLookupURL() {
        let url = VersionCheckService.lookupURL(bundleId: "com.example.app")!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "bundleId" }?.value, "com.example.app")
        XCTAssertNil(items.first { $0.name == "country" })
        #if os(macOS)
        XCTAssertEqual(items.first { $0.name == "entity" }?.value, "macSoftware")
        #else
        XCTAssertNil(items.first { $0.name == "entity" })
        #endif
    }
}
