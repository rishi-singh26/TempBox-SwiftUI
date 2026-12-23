//
//  AppStore.swift
//  TempBox
//
//  Created by Rishi Singh on 06/04/26.
//

import SwiftUI
import StoreKit

@Observable
final class AppStore {
    let WebViewAppearenceKey = "webViewAppearence"
    let LoadRemoteImagesKey = "loadRemoteImages"
    let ShowImagesBlockedBannerKey = "showImagesBlockedBanner"
    let CheckForUpdatesAutomaticallyKey = "checkForUpdatesAutomatically"
    let SeenOnBoardingViewKey = "seenOnBoardingView2.0.7"
    let SeenDisclaimerViewKey = "seenDisclaimerView2.0.7"
    // MARK: - Theme
    var selectedAccentColorData: AccentColorData {
        didSet { self.saveAccentColorData(selectedAccentColorData) }
    }
    var customColors: [AccentColorData] = [] {
        // Not while restoring: `@Observable` runs this observer inside `init` too, which would
        // rewrite the file on every launch (and replace an unreadable file with an empty list).
        didSet { if !isRestoringColors { saveCustomColorsToFile() } }
    }
    @ObservationIgnored private var isRestoringColors = false

    // MARK: - UserDefaults
    private let defaults: UserDefaults
    /// Where custom colors are saved. Tests pass a temporary file.
    private let customColorsURL: URL

    var webViewAppearence: String {
        didSet { defaults.set(webViewAppearence, forKey: WebViewAppearenceKey) }
    }
    /// Show images that an email loads from the internet. Off by default: they let senders see that an email was opened.
    var loadRemoteImages: Bool {
        didSet { defaults.set(loadRemoteImages, forKey: LoadRemoteImagesKey) }
    }
    /// Show the "Images blocked" bar above an email whose images are blocked. On by default.
    var showImagesBlockedBanner: Bool {
        didSet { defaults.set(showImagesBlockedBanner, forKey: ShowImagesBlockedBannerKey) }
    }
    /// Look for a new App Store version when the app opens. On by default.
    var checkForUpdatesAutomatically: Bool {
        didSet { defaults.set(checkForUpdatesAutomatically, forKey: CheckForUpdatesAutomaticallyKey) }
    }
    var webViewColorScheme: WebViewColorScheme {
        WebViewColorScheme(rawValue: webViewAppearence) ?? .system
    }

    private var seenOnBoardingView: Bool
    var showOnboarding: Bool = false
    
    private var seenDisclaimerView: Bool
    var showDisclaimer: Bool = false

    // MARK: - Init

    init(defaults: UserDefaults = .standard, customColorsURL: URL = AppStore.defaultCustomColorsURL) {
        self.defaults = defaults
        self.customColorsURL = customColorsURL
        webViewAppearence = defaults.string(forKey: WebViewAppearenceKey) ?? WebViewColorScheme.system.rawValue
        loadRemoteImages = defaults.bool(forKey: LoadRemoteImagesKey)
        showImagesBlockedBanner = defaults.object(forKey: ShowImagesBlockedBannerKey) as? Bool ?? true
        checkForUpdatesAutomatically = defaults.object(forKey: CheckForUpdatesAutomaticallyKey) as? Bool ?? true
        seenOnBoardingView = defaults.bool(forKey: SeenOnBoardingViewKey)
        seenDisclaimerView = defaults.bool(forKey: SeenDisclaimerViewKey)
        if let saved = Self.loadAccentColorData(from: defaults) {
            selectedAccentColorData = saved
        } else {
            selectedAccentColorData = AppStore.defaultAccentColors.first!
        }
        #if os(iOS)
        isRestoringColors = true
        customColors = Self.loadCustomColors(from: customColorsURL)
        isRestoringColors = false
        #endif
    }

    // MARK: - Color helpers

    func accentColor(colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .dark:
            return selectedAccentColorData.dark
        case .light:
            return selectedAccentColorData.light
        @unknown default:
            return Color(hex: AppStore.appAccentColorHex)
        }
    }

    func addCustomColor(_ color: AccentColorData) {
        guard !customColors.contains(color) else { return }
        customColors.append(color)
    }

    func deleteCustomColor(colorData: AccentColorData) {
        customColors.removeAll { $0.id == colorData.id }
    }

    // MARK: - Onboarding
    func prfomrOnbordingCheck() async {
        try? await Task.sleep(for: .seconds(0.2))
        if !self.seenOnBoardingView {
            await MainActor.run {
                self.showOnboarding = true
            }
        } else {
            Task(operation: self.performDisclaimerCheck)
        }
    }

    func hideOnboardingSheet() {
        seenOnBoardingView = true
        defaults.set(true, forKey: SeenOnBoardingViewKey)
        showOnboarding = false
    }
    
    // MARK: - Disclaimer
    func performDisclaimerCheck() async {
        try? await Task.sleep(for: .seconds(0.2))
        if !self.seenDisclaimerView {
            await MainActor.run {
                self.showDisclaimer = true
            }
        }
    }

    func hideDisclaimerSheet() {
        seenDisclaimerView = true
        defaults.set(true, forKey: SeenDisclaimerViewKey)
        showDisclaimer = false
    }
}

// MARK: - Static values

extension AppStore {
    static let appId = "6575345984"
    static let appAccentColorHex = "#BA1F33"
    static let appAccentColorDarkHex = "#BB2136"

    private static let customAccentColorsKey = "customAccentColors"
    private static let accentColorDataKey = "accentColorData"

    static let defaultAccentColors: [AccentColorData] = [
        AccentColorData(id: "1", name: "Classic Red", light: Color(hex: appAccentColorHex), dark: Color(hex: appAccentColorDarkHex)),
        AccentColorData(id: "2", name: "Black & White", light: Color(hex: "111111"), dark: Color(hex: "fdfdfd")), // Black / White
        AccentColorData(id: "4", name: "Dark Green", light: Color(hex: "0d6b75"), dark: Color(hex: "18848f")), // Dark green
        AccentColorData(id: "5", name: "Bright Orange", light: Color(hex: "fa4300"), dark: Color(hex: "fc5b21")), // Bright orange
    ]
}

// MARK: - UserDefaults persistence

extension AppStore {
    private func saveAccentColorData(_ data: AccentColorData) {
        if let encoded = try? JSONEncoder().encode(data) {
            defaults.set(encoded, forKey: AppStore.accentColorDataKey)
        }
    }

    private static func loadAccentColorData(from defaults: UserDefaults = .standard) -> AccentColorData? {
        guard let savedData = defaults.data(forKey: AppStore.accentColorDataKey) else { return nil }
        return try? JSONDecoder().decode(AccentColorData.self, from: savedData)
    }

    static var defaultCustomColorsURL: URL {
        URL.documentsDirectory.appending(path: "CustomAccentColors.json")
    }

    private func saveCustomColorsToFile() {
        do {
            let data = try JSONEncoder().encode(customColors)
            try data.write(to: customColorsURL, options: .atomic)
        } catch {
            print("AppStore: error saving custom colors: \(error)")
        }
    }

    private static func loadCustomColors(from url: URL) -> [AccentColorData] {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode([AccentColorData].self, from: data)
        } catch {
            return []
        }
    }
}

// MARK: - Future GitHub color fetch (stub)

extension AppStore {
    func fetchAccentColorOptionsFromGitHub() {
        // Example URL: Replace with actual endpoint
//        guard let url = URL(string: "https://raw.githubusercontent.com/yourname/yourrepo/main/colors.json") else {
//            print("Invalid URL")
//            return
//        }
//        
//        URLSession.shared.dataTask(with: url) { data, response, error in
//            if let error = error {
//                print("Fetch error: \(error.localizedDescription)")
//                return
//            }
//            guard let data = data else { return }
//            
//            do {
//                // Update decoder depending on your JSON format
//                let decodedColors = try JSONDecoder().decode([AccentColorData].self, from: data)
//                DispatchQueue.main.async {
//                    // You may want to merge, replace, or selectively update
//                    print("Fetched \(decodedColors.count) accent colors.")
//                    // self.allAccentColors = decodedColors + AppController.builtInColors
//                }
//            } catch {
//                print("JSON decode error: \(error)")
//            }
//        }.resume()
        // Stub — replace with real endpoint when available
        print("AppStore.fetchAccentColorOptionsFromGitHub: not yet implemented")
    }
}


// MARK: - AccentColorMode
struct AccentColorData: Identifiable, Equatable {
    let id: String
    let name: String
    let light: Color
    let dark: Color
    var isSame: Bool {
        light == dark
    }
    
    // Manual decoding from hex strings
    enum CodingKeys: String, CodingKey {
        case id, name, lightHex, darkHex
    }
}

extension AccentColorData: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let lightHex = try container.decode(String.self, forKey: .lightHex)
        light = Color(hex: lightHex)
        let darkHex = try container.decode(String.self, forKey: .darkHex)
        dark = Color(hex: darkHex)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(light.toHex(), forKey: .lightHex)
        try container.encode(dark.toHex(), forKey: .darkHex)
    }
}


// MARK: - WebViewColorScheme
enum WebViewColorScheme: String, CaseIterable {
    case light, dark, system
    
    var displayName: String {
        rawValue.capitalized
    }
}

// MARK: - Developer tools (debug builds only)

#if DEBUG
extension AppStore {
    /// A set of saved flags that can be reset together. Tip jar flags belong to `IAPManager`.
    enum DefaultsGroup: String, CaseIterable, Identifiable {
        case appearance = "Appearance"
        case emails = "Emails"
        case updates = "Updates"
        case onboarding = "Onboarding"

        var id: String { rawValue }
    }

    /// Puts the group back to its first-launch state, in memory and on disk.
    /// Custom colors (a file) and the tip jar flags are not touched.
    func resetDefaults(_ group: DefaultsGroup) {
        let keys: [String]
        switch group {
        case .appearance:
            webViewAppearence = WebViewColorScheme.system.rawValue
            selectedAccentColorData = AppStore.defaultAccentColors.first!
            keys = [WebViewAppearenceKey, AppStore.accentColorDataKey]
        case .emails:
            loadRemoteImages = false
            showImagesBlockedBanner = true
            keys = [LoadRemoteImagesKey, ShowImagesBlockedBannerKey]
        case .updates:
            checkForUpdatesAutomatically = true
            keys = [CheckForUpdatesAutomaticallyKey, VersionCheckService.Keys.lastCheck,
                    VersionCheckService.Keys.snoozedVersion, VersionCheckService.Keys.snoozedAt]
        case .onboarding:
            seenOnBoardingView = false
            seenDisclaimerView = false
            keys = [SeenOnBoardingViewKey, SeenDisclaimerViewKey]
        }
        // The property observers above write the defaults back, so remove the keys last.
        keys.forEach { defaults.removeObject(forKey: $0) }
    }

    /// Every group above. Does not include the tip jar flags.
    func resetAllDefaults() {
        DefaultsGroup.allCases.forEach(resetDefaults)
    }
}
#endif
