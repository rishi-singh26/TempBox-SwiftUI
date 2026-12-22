//
//  AppStoreTests.swift
//  TempBoxTests
//

import XCTest
import SwiftUI
@testable import TempBox

final class AppStoreTests: XCTestCase {

    private let suiteName = "com.test.AppStoreTests"
    private var defaults: UserDefaults!
    /// Custom colors never touch the real file in tests.
    private var colorsURL: URL!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        colorsURL = URL.temporaryDirectory.appending(path: "CustomAccentColors-\(UUID().uuidString).json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        try? FileManager.default.removeItem(at: colorsURL)
        colorsURL = nil
        super.tearDown()
    }

    @MainActor
    private func makeSUT() -> AppStore {
        AppStore(defaults: defaults, customColorsURL: colorsURL)
    }

    @MainActor private var onboardingKey: String { makeSUT().SeenOnBoardingViewKey }
    @MainActor private var disclaimerKey: String { makeSUT().SeenDisclaimerViewKey }

    @MainActor
    func testCheckForUpdatesAutomaticallyDefaultsOnAndPersists() {
        let sut = makeSUT()
        XCTAssertTrue(sut.checkForUpdatesAutomatically)
        sut.checkForUpdatesAutomatically = false
        XCTAssertFalse(defaults.bool(forKey: "checkForUpdatesAutomatically"))
        XCTAssertFalse(makeSUT().checkForUpdatesAutomatically)
    }

    @MainActor
    func testResetAllDefaultsRestoresFirstLaunchState() {
        let sut = makeSUT()
        sut.loadRemoteImages = true
        sut.showImagesBlockedBanner = false
        sut.checkForUpdatesAutomatically = false
        sut.webViewAppearence = WebViewColorScheme.dark.rawValue
        sut.selectedAccentColorData = AppStore.defaultAccentColors[1]
        sut.hideOnboardingSheet()
        defaults.set("2027.2", forKey: "versionCheck.snoozedVersion")
        defaults.set(true, forKey: "hasTippedSmall")

        sut.resetAllDefaults()

        XCTAssertFalse(sut.loadRemoteImages)
        XCTAssertTrue(sut.showImagesBlockedBanner)
        XCTAssertTrue(sut.checkForUpdatesAutomatically)
        XCTAssertEqual(sut.webViewAppearence, WebViewColorScheme.system.rawValue)
        XCTAssertEqual(sut.selectedAccentColorData.id, AppStore.defaultAccentColors[0].id)
        for key in ["loadRemoteImages", "showImagesBlockedBanner", "checkForUpdatesAutomatically", "webViewAppearence",
                    "accentColorData", "seenOnBoardingView2.0.7", "versionCheck.snoozedVersion"] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
        XCTAssertTrue(defaults.bool(forKey: "hasTippedSmall"), "tip flags are not part of Reset All")
        // A new store reads the same first-launch values.
        let fresh = makeSUT()
        XCTAssertTrue(fresh.showImagesBlockedBanner)
        XCTAssertEqual(fresh.selectedAccentColorData.id, AppStore.defaultAccentColors[0].id)
    }

    @MainActor
    func testResetOneGroupLeavesOthers() {
        let sut = makeSUT()
        sut.loadRemoteImages = true
        sut.checkForUpdatesAutomatically = false
        sut.resetDefaults(.emails)
        XCTAssertFalse(sut.loadRemoteImages)
        XCTAssertFalse(sut.checkForUpdatesAutomatically)
    }

    // MARK: - Init defaults

    @MainActor
    func testInit_defaultWebViewAppearence_isSystem() {
        let sut = makeSUT()
        XCTAssertEqual(sut.webViewAppearence, WebViewColorScheme.system.rawValue)
    }

    @MainActor
    func testInit_webViewAppearence_restoredFromDefaults() {
        defaults.set(WebViewColorScheme.dark.rawValue, forKey: "webViewAppearence")
        let sut = makeSUT()
        XCTAssertEqual(sut.webViewAppearence, WebViewColorScheme.dark.rawValue)
    }

    // MARK: - Remote images

    @MainActor
    func testLoadRemoteImages_isOffByDefault() {
        XCTAssertFalse(makeSUT().loadRemoteImages)
    }

    @MainActor
    func testLoadRemoteImages_restoredFromDefaults() {
        defaults.set(true, forKey: "loadRemoteImages")
        XCTAssertTrue(makeSUT().loadRemoteImages)
    }

    @MainActor
    func testLoadRemoteImages_changeIsPersisted() {
        let sut = makeSUT()
        sut.loadRemoteImages = true
        XCTAssertTrue(defaults.bool(forKey: "loadRemoteImages"))
        XCTAssertTrue(makeSUT().loadRemoteImages, "A new launch sees the saved choice")
        sut.loadRemoteImages = false
        XCTAssertFalse(defaults.bool(forKey: "loadRemoteImages"))
        XCTAssertFalse(makeSUT().loadRemoteImages)
    }

    @MainActor
    func testLoadRemoteImages_doesNotAffectOtherSettings() {
        let sut = makeSUT()
        sut.webViewAppearence = WebViewColorScheme.dark.rawValue
        sut.loadRemoteImages = true
        XCTAssertEqual(makeSUT().webViewAppearence, WebViewColorScheme.dark.rawValue)
    }

    @MainActor
    func testShowImagesBlockedBanner_isOnByDefault() {
        XCTAssertTrue(makeSUT().showImagesBlockedBanner)
    }

    @MainActor
    func testShowImagesBlockedBanner_restoredFromDefaults() {
        defaults.set(false, forKey: "showImagesBlockedBanner")
        XCTAssertFalse(makeSUT().showImagesBlockedBanner)
    }

    @MainActor
    func testShowImagesBlockedBanner_changeIsPersisted() {
        let sut = makeSUT()
        sut.showImagesBlockedBanner = false
        XCTAssertFalse(makeSUT().showImagesBlockedBanner)
        sut.showImagesBlockedBanner = true
        XCTAssertTrue(makeSUT().showImagesBlockedBanner)
    }

    @MainActor
    func testShowImagesBlockedBanner_doesNotAffectLoadRemoteImages() {
        let sut = makeSUT()
        sut.loadRemoteImages = true
        sut.showImagesBlockedBanner = false
        let reloaded = makeSUT()
        XCTAssertTrue(reloaded.loadRemoteImages)
        XCTAssertFalse(reloaded.showImagesBlockedBanner)
        sut.loadRemoteImages = false
        XCTAssertFalse(makeSUT().loadRemoteImages)
        XCTAssertFalse(makeSUT().showImagesBlockedBanner)
    }

    @MainActor
    func testInit_selectedAccentColor_defaultsToFirst() {
        let sut = makeSUT()
        XCTAssertEqual(sut.selectedAccentColorData.id, AppStore.defaultAccentColors.first!.id)
    }

    @MainActor
    func testInit_showOnboarding_isFalseByDefault() {
        let sut = makeSUT()
        XCTAssertFalse(sut.showOnboarding)
    }

    // MARK: - webViewAppearence persistence

    @MainActor
    func testWebViewAppearence_didSet_persistsToDefaults() {
        let sut = makeSUT()
        sut.webViewAppearence = WebViewColorScheme.light.rawValue
        XCTAssertEqual(defaults.string(forKey: "webViewAppearence"), WebViewColorScheme.light.rawValue)
    }

    @MainActor
    func testWebViewColorScheme_computedFromString() {
        let sut = makeSUT()
        sut.webViewAppearence = WebViewColorScheme.dark.rawValue
        XCTAssertEqual(sut.webViewColorScheme, .dark)
    }

    @MainActor
    func testWebViewColorScheme_invalidString_fallsBackToSystem() {
        let sut = makeSUT()
        sut.webViewAppearence = "invalid"
        XCTAssertEqual(sut.webViewColorScheme, .system)
    }

    // MARK: - webViewColorScheme all cases

    @MainActor
    func testWebViewColorScheme_allCases() {
        let sut = makeSUT()
        for scheme in WebViewColorScheme.allCases {
            sut.webViewAppearence = scheme.rawValue
            XCTAssertEqual(sut.webViewColorScheme, scheme, "Expected \(scheme) for rawValue \(scheme.rawValue)")
        }
    }

    // MARK: - accentColor

    @MainActor
    func testAccentColor_lightScheme_returnsLightColor() {
        let sut = makeSUT()
        let color = sut.accentColor(colorScheme: .light)
        XCTAssertEqual(color, sut.selectedAccentColorData.light)
    }

    @MainActor
    func testAccentColor_darkScheme_returnsDarkColor() {
        let sut = makeSUT()
        let color = sut.accentColor(colorScheme: .dark)
        XCTAssertEqual(color, sut.selectedAccentColorData.dark)
    }

    // MARK: - addCustomColor / deleteCustomColor

    @MainActor
    func testAddCustomColor_appendsToArray() {
        let sut = makeSUT()
        let newColor = AccentColorData(id: "test-color", name: "Test Blue",
                                       light: Color(hex: "#0000FF"),
                                       dark: Color(hex: "#3333FF"))
        sut.addCustomColor(newColor)
        XCTAssertTrue(sut.customColors.contains(newColor))
    }

//    @MainActor
//    func testAddCustomColor_duplicate_notAddedTwice() {
//        let sut = makeSUT()
//        let color = AccentColorData(id: "dup-color", name: "Dup",
//                                    light: Color(hex: "#FF0000"),
//                                    dark: Color(hex: "#FF3333"))
//        sut.addCustomColor(color)
//        sut.addCustomColor(color)
//        let matches = sut.customColors.filter { $0.id == "dup-color" }
//        XCTAssertEqual(matches.count, 1)
//    }

    @MainActor
    func testDeleteCustomColor_removesById() {
        let sut = makeSUT()
        let color = AccentColorData(id: "del-color", name: "Del",
                                    light: Color(hex: "#00FF00"),
                                    dark: Color(hex: "#33FF33"))
        sut.addCustomColor(color)
        XCTAssertTrue(sut.customColors.contains(color))
        sut.deleteCustomColor(colorData: color)
        XCTAssertFalse(sut.customColors.contains(color))
    }

    @MainActor
    func testDeleteCustomColor_nonExistent_noChange() {
        let sut = makeSUT()
        let ghost = AccentColorData(id: "ghost", name: "Ghost",
                                    light: Color(hex: "#FFFFFF"),
                                    dark: Color(hex: "#000000"))
        let countBefore = sut.customColors.count
        sut.deleteCustomColor(colorData: ghost)
        XCTAssertEqual(sut.customColors.count, countBefore)
    }

    // MARK: - Custom color storage

    private func color(_ id: String, light: String = "#0000FF", dark: String = "#3333FF") -> AccentColorData {
        AccentColorData(id: id, name: "Color \(id)", light: Color(hex: light), dark: Color(hex: dark))
    }

    @MainActor
    func testCustomColors_startEmptyWhenNoFileExists() {
        XCTAssertTrue(makeSUT().customColors.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: colorsURL.path), "Launching must not write the file")
    }

#if os(iOS)   // custom colors are only loaded on iOS
    @MainActor
    func testCustomColors_addedColorsAreSavedAndLoadedByANewInstance() {
        let first = makeSUT()
        first.addCustomColor(color("a", light: "#FF0000", dark: "#00FF00"))
        first.addCustomColor(color("b"))

        let second = makeSUT()   // a new launch
        XCTAssertEqual(second.customColors.map(\.id), ["a", "b"])
        XCTAssertEqual(second.customColors.first?.name, "Color a")
        XCTAssertEqual(second.customColors.first, color("a", light: "#FF0000", dark: "#00FF00"))
    }

    @MainActor
    func testCustomColors_deleteIsSaved() {
        let first = makeSUT()
        first.addCustomColor(color("a"))
        first.addCustomColor(color("b"))
        first.deleteCustomColor(colorData: color("a"))
        XCTAssertEqual(makeSUT().customColors.map(\.id), ["b"])
    }

    @MainActor
    func testCustomColors_addingAfterLaunchKeepsEarlierColors() {
        makeSUT().addCustomColor(color("a"))
        let second = makeSUT()
        second.addCustomColor(color("b"))   // must not overwrite the saved "a"
        XCTAssertEqual(makeSUT().customColors.map(\.id), ["a", "b"])
    }

#endif

    @MainActor
    func testCustomColors_corruptFileIsIgnored() throws {
        try Data("not json".utf8).write(to: colorsURL)
        XCTAssertTrue(makeSUT().customColors.isEmpty)
        // Launching must not replace a file it could not read.
        XCTAssertEqual(try Data(contentsOf: colorsURL), Data("not json".utf8))
    }

    @MainActor
    func testCustomColors_usesTheGivenFileOnly() {
        makeSUT().addCustomColor(color("a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: colorsURL.path))
        let other = URL.temporaryDirectory.appending(path: "other-\(UUID().uuidString).json")
        XCTAssertTrue(AppStore(defaults: defaults, customColorsURL: other).customColors.isEmpty)
    }

    @MainActor
    func testSelectedAccentColor_isPersistedAndRestored() {
        let first = makeSUT()
        first.selectedAccentColorData = color("pick", light: "#112233", dark: "#445566")
        let second = makeSUT()
        XCTAssertEqual(second.selectedAccentColorData.id, "pick")
        XCTAssertEqual(second.selectedAccentColorData, color("pick", light: "#112233", dark: "#445566"))
    }

    @MainActor
    func testDefaultCustomColorsURL_isInDocuments() {
        XCTAssertEqual(AppStore.defaultCustomColorsURL.lastPathComponent, "CustomAccentColors.json")
        XCTAssertEqual(AppStore.defaultCustomColorsURL.deletingLastPathComponent().standardizedFileURL,
                       URL.documentsDirectory.standardizedFileURL)
    }

    // MARK: - Onboarding

    @MainActor
    func testPrfomrOnbordingCheck_seenOnBoardingFalse_setsShowOnboardingTrue() async {
        defaults.set(false, forKey: onboardingKey)
        let sut = makeSUT()
        await sut.prfomrOnbordingCheck()
        XCTAssertTrue(sut.showOnboarding)
    }

    @MainActor
    func testPrfomrOnbordingCheck_seenOnBoardingTrue_doesNotShowOnboarding() async {
        defaults.set(true, forKey: onboardingKey)
        let sut = makeSUT()
        await sut.prfomrOnbordingCheck()
        XCTAssertFalse(sut.showOnboarding)
    }

    @MainActor
    func testHideOnboardingSheet_setsSeenInDefaultsAndHidesSheet() {
        defaults.set(false, forKey: onboardingKey)
        let sut = makeSUT()
        sut.showOnboarding = true
        sut.hideOnboardingSheet()
        XCTAssertFalse(sut.showOnboarding)
        XCTAssertTrue(defaults.bool(forKey: onboardingKey),
                      "seenOnBoardingView should be persisted to defaults")
    }
    
    // MARK: - Disclaimer

    @MainActor
    func testPrfomrDisclaimerCheck_seenDisclaimerFalse_setsShowDisclaimerTrue() async {
        defaults.set(false, forKey: disclaimerKey)
        let sut = makeSUT()
        await sut.performDisclaimerCheck()
        XCTAssertTrue(sut.showDisclaimer)
    }

    @MainActor
    func testPrfomrDisclaimerCheck_seenDisclaimerFalse_doesNotShowDisclaimer() async {
        defaults.set(true, forKey: disclaimerKey)
        let sut = makeSUT()
        await sut.performDisclaimerCheck()
        XCTAssertFalse(sut.showDisclaimer)
    }

    @MainActor
    func testHideDisclaimerSheet_setsSeenInDefaultsAndHidesSheet() {
        defaults.set(false, forKey: disclaimerKey)
        let sut = makeSUT()
        sut.showDisclaimer = true
        sut.hideDisclaimerSheet()
        XCTAssertFalse(sut.showDisclaimer)
        XCTAssertTrue(defaults.bool(forKey: disclaimerKey),
                      "seenDisclaimerView should be persisted to defaults")
    }

    @MainActor
    func testHideOnboardingSheet_subsequentCheck_doesNotShowOnboarding() async {
        let sut = makeSUT()
        sut.hideOnboardingSheet()
        // Create a second store reading the same defaults
        let sut2 = AppStore(defaults: defaults)
        await sut2.prfomrOnbordingCheck()
        XCTAssertFalse(sut2.showOnboarding)
    }

    // MARK: - selectedAccentColorData persistence

    @MainActor
    func testSelectedAccentColorData_persistedAndRestoredAcrossInstances() {
        let sut1 = makeSUT()
        let newColor = AppStore.defaultAccentColors[1]
        sut1.selectedAccentColorData = newColor

        let sut2 = AppStore(defaults: defaults)
        XCTAssertEqual(sut2.selectedAccentColorData.id, newColor.id)
    }

    // MARK: - WebViewColorScheme enum

    func testWebViewColorScheme_displayName_isCapitalized() {
        for scheme in WebViewColorScheme.allCases {
            XCTAssertEqual(scheme.displayName, scheme.rawValue.capitalized)
        }
    }

    func testWebViewColorScheme_allCasesCount() {
        XCTAssertEqual(WebViewColorScheme.allCases.count, 3)
    }

    // MARK: - Static constants

    func testDefaultAccentColors_notEmpty() {
        XCTAssertFalse(AppStore.defaultAccentColors.isEmpty)
    }

    func testAppId_notEmpty() {
        XCTAssertFalse(AppStore.appId.isEmpty)
    }

    func testAppAccentColorHex_validFormat() {
        XCTAssertTrue(AppStore.appAccentColorHex.hasPrefix("#"))
    }
}
