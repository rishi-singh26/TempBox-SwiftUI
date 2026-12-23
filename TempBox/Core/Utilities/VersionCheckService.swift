//
//  VersionCheckService.swift
//  TempBox
//
//  Created by Rishi Singh on 14/04/26.
//

import Foundation
import OSLog

/// Asks the App Store lookup API whether a newer version is published for this platform.
/// Automatic checks are throttled, snoozable and prompt at most once per launch; manual checks are not.
@MainActor
final class VersionCheckService {
    static let shared = VersionCheckService()

    /// Minimum time between automatic lookups.
    static let checkInterval: TimeInterval = 6 * 3600
    /// How long dismissing the prompt hides that version from automatic checks.
    static let snoozeInterval: TimeInterval = 3 * 86400

    enum Trigger { case automatic, manual }

    enum Outcome {
        case updateAvailable(ReturnResult)
        case upToDate
        /// Automatic check that did nothing (throttled, snoozed, already prompted, cancelled).
        case skipped
        case failed
    }

    private let session: URLSession
    private let defaults: UserDefaults
    private let bundleId: String?
    private let currentVersion: String?
    private let osVersion: OperatingSystemVersion
    private let now: () -> Date
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TempBox", category: "VersionCheck")

    private var promptedThisLaunch = false
    private var requestsInFlight = 0

    enum Keys {
        static let lastCheck = "versionCheck.lastCheckDate"
        static let snoozedVersion = "versionCheck.snoozedVersion"
        static let snoozedAt = "versionCheck.snoozedAt"
    }

    init(session: URLSession? = nil,
         defaults: UserDefaults = .standard,
         bundleId: String? = Bundle.main.bundleIdentifier,
         currentVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
         now: @escaping () -> Date = Date.init) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
        self.defaults = defaults
        self.bundleId = bundleId
        self.currentVersion = currentVersion
        self.osVersion = osVersion
        self.now = now
    }

    func check(_ trigger: Trigger) async -> Outcome {
        if trigger == .automatic {
            guard !promptedThisLaunch, requestsInFlight == 0, !isThrottled else { return .skipped }
        }
        guard let bundleId, let currentVersion, let url = Self.lookupURL(bundleId: bundleId) else {
            return .failed
        }

        requestsInFlight += 1
        defer { requestsInFlight -= 1 }

        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await session.data(for: request)
            if Task.isCancelled { return .skipped }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let listing = Self.parse(data) else {
                logger.error("Lookup returned no usable listing")
                return .failed
            }
            defaults.set(now(), forKey: Keys.lastCheck)

            guard currentVersion.compare(listing.version, options: .numeric) == .orderedAscending,
                  Self.isInstallable(minimumOS: listing.minimumOS, on: osVersion) else {
                return .upToDate
            }
            if trigger == .automatic, isSnoozed(version: listing.version) { return .skipped }

            return .updateAvailable(ReturnResult(currentVersion: currentVersion,
                                                 availableVersion: listing.version,
                                                 releaseNotes: listing.releaseNotes,
                                                 appLogo: listing.appLogo,
                                                 appURL: listing.appURL))
        } catch is CancellationError {
            return .skipped
        } catch let error as URLError where error.code == .cancelled {
            return .skipped
        } catch {
            logger.error("Lookup failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    /// Call once the update prompt is actually on screen. Automatic checks then stay quiet until
    /// the next launch. Not done in `check`, so a prompt that could not be shown is tried again.
    func markPrompted() {
        promptedThisLaunch = true
    }

    /// Hides this version from automatic checks for `snoozeInterval`.
    func snooze(version: String) {
        defaults.set(version, forKey: Keys.snoozedVersion)
        defaults.set(now(), forKey: Keys.snoozedAt)
    }

    private var isThrottled: Bool {
        guard let last = defaults.object(forKey: Keys.lastCheck) as? Date else { return false }
        let elapsed = now().timeIntervalSince(last)
        return elapsed >= 0 && elapsed < Self.checkInterval
    }

    private func isSnoozed(version: String) -> Bool {
        guard defaults.string(forKey: Keys.snoozedVersion) == version,
              let at = defaults.object(forKey: Keys.snoozedAt) as? Date else { return false }
        let elapsed = now().timeIntervalSince(at)
        return elapsed >= 0 && elapsed < Self.snoozeInterval
    }

    // MARK: - Pure helpers

    /// The bundle id is shared by the iOS and Mac listings, so a Mac build asks for the Mac record.
    static func lookupURL(bundleId: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        var items = [URLQueryItem(name: "bundleId", value: bundleId)]
        #if os(macOS)
        items.append(URLQueryItem(name: "entity", value: "macSoftware"))
        #endif
        components?.queryItems = items
        return components?.url
    }

    struct Listing: Equatable {
        var version: String
        var appURL: String
        var releaseNotes: String
        var appLogo: String
        var minimumOS: String?
    }

    static func parse(_ data: Data) -> Listing? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (root["results"] as? [[String: Any]])?.first,
              let version = first["version"] as? String, !version.isEmpty,
              let trackURL = first["trackViewUrl"] as? String,
              let appURL = trackURL.components(separatedBy: "?").first,
              URL(string: appURL)?.scheme == "https" else {
            return nil
        }
        return Listing(version: version,
                       appURL: appURL,
                       releaseNotes: first["releaseNotes"] as? String ?? "",
                       appLogo: first["artworkUrl512"] as? String ?? "",
                       minimumOS: first["minimumOsVersion"] as? String)
    }

    /// True when the OS meets the listing's minimum. Unknown or unparsable minimums count as installable.
    static func isInstallable(minimumOS: String?, on os: OperatingSystemVersion) -> Bool {
        guard let minimumOS else { return true }
        let parts = minimumOS.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, !parts.contains(where: { $0 == nil }) else { return true }
        let required = parts.compactMap { $0 }
        let current = [os.majorVersion, os.minorVersion, os.patchVersion]
        for (index, value) in required.prefix(3).enumerated() where value != current[index] {
            return current[index] > value
        }
        return true
    }

    struct ReturnResult: Identifiable, Equatable {
        private(set) var id: String = UUID().uuidString
        var currentVersion: String
        var availableVersion: String
        var releaseNotes: String
        var appLogo: String
        var appURL: String
    }
}
