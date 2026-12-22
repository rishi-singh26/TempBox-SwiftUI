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
    }

    var body: some View {
        ContentView()
            .sheet(item: $updateAppInfo, onDismiss: {
                if let shownVersion { VersionCheckService.shared.snooze(version: shownVersion) }
                shownVersion = nil
            }) { info in
                AppUpdateView(appInfo: info, forcedUpdate: false)
            }
            // Runs again when the setting is turned on or the connection returns.
            .task(id: CheckKey(enabled: appStore.checkForUpdatesAutomatically, connected: isConnected ?? true)) {
                guard appStore.checkForUpdatesAutomatically, isConnected ?? true else { return }
                if case .updateAvailable(let info) = await VersionCheckService.shared.check(.automatic) {
                    shownVersion = info.availableVersion
                    updateAppInfo = info
                }
            }
    }
}
