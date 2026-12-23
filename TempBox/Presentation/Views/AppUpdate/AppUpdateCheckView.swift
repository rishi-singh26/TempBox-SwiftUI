//
//  AppUpdateCheckView.swift
//  TempBox
//
//  Created by Rishi Singh on 14/04/26.
//

import SwiftUI

struct AppUpdateCheckView: View {
    @Environment(AppStore.self) private var appStore
    @Environment(\.isNetworkConnected) private var isConnected
    @State private var updateAppInfo: VersionCheckService.ReturnResult?
    /// The version whose sheet was shown, snoozed however the sheet is closed.
    @State private var shownVersion: String?

    private struct CheckKey: Equatable {
        var enabled: Bool
        var connected: Bool
        /// Onboarding and the disclaimer are sheets of `ContentView`; an update sheet cannot open over them.
        var sheetsBusy: Bool
    }

    private var sheetsBusy: Bool { appStore.showOnboarding || appStore.showDisclaimer }

    var body: some View {
        ContentView()
            .sheet(item: $updateAppInfo, onDismiss: {
                if let shownVersion { VersionCheckService.shared.snooze(version: shownVersion) }
                shownVersion = nil
            }) { info in
                // Tapping Update is not a dismissal: that version is not snoozed.
                AppUpdateView(appInfo: info, onUpdate: { shownVersion = nil })
            }
            // Runs again when the setting is turned on, the connection returns or the other sheets close.
            .task(id: CheckKey(enabled: appStore.checkForUpdatesAutomatically,
                               connected: isConnected ?? true, sheetsBusy: sheetsBusy)) {
                guard appStore.checkForUpdatesAutomatically, isConnected ?? true, !sheetsBusy else { return }
                // Onboarding hands over to the disclaimer after 0.2 s; let that settle first.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                guard case .updateAvailable(let info) = await VersionCheckService.shared.check(.automatic),
                      !Task.isCancelled, !sheetsBusy else { return }
                VersionCheckService.shared.markPrompted()
                shownVersion = info.availableVersion
                updateAppInfo = info
            }
    }
}
