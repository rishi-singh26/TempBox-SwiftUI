//
//  GeneralSettingsView.swift
//  TempBox
//

import SwiftUI
import SwiftData

struct GeneralSettingsView: View {
    @Environment(AppStore.self) private var appStore
    @Environment(\.colorScheme) private var colorScheme

    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted },
           sort: \Address.createdAt, order: .reverse)
    private var addresses: [Address]

    @State private var showAddressImages = false

    @State private var isCheckingForUpdate = false
    @State private var availableUpdate: VersionCheckService.ReturnResult?
    @State private var updateAlert: UpdateAlert?

    private enum UpdateAlert: String, Identifiable {
        case upToDate, failed
        var id: String { rawValue }
    }

    private var blockedSummary: String {
        let count = addresses.filter(\.blocksRemoteImages).count
        return count == 0 ? "None" : "\(count) blocked"
    }

    var body: some View {
        @Bindable var appStore = appStore
        Form {
            Section {
                Toggle("Show Images in Emails", isOn: $appStore.loadRemoteImages)
                Button {
                    showAddressImages = true
                } label: {
                    HStack {
                        Text("Images for Individual Addresses")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(blockedSummary)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!appStore.loadRemoteImages)
            } header: {
                Text("Emails")
            } footer: {
                Text("Many emails show pictures that are stored on the sender's servers. When this is on, those pictures are shown, and the sender can tell that you opened the email. When it is off, your email stays more private, but some emails may look incomplete. While it is on, you can turn pictures off for individual addresses. You can also show the pictures of a single email from its menu.")
            }
            Section {
                Toggle("Images Blocked Banner", isOn: $appStore.showImagesBlockedBanner)
            } footer: {
                Text("Shows a bar above an email when its images are blocked. It only appears when an email's images are blocked. You can still show them from the email's menu.")
            }
            Section {
                Toggle("Check automatically", isOn: $appStore.checkForUpdatesAutomatically)
                HStack {
                    Text("Check for updates now")
                    Spacer()
                    if isCheckingForUpdate {
                        ProgressView().controlSize(.small)
                    }
                    Button("Check", action: checkForUpdates)
                        .disabled(isCheckingForUpdate)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Asks the App Store whether a newer version of TempBox is available.")
            }
        }
#if os(macOS)
        .formStyle(.grouped)
#endif
        .sheet(item: $availableUpdate) { info in
            AppUpdateView(appInfo: info)
        }
        .sheet(isPresented: $showAddressImages) {
            AddressImagesSettingsView()
                .sheetAppearanceSetup(tint: appStore.accentColor(colorScheme: colorScheme))
                .presentationDetents([.medium, .large])
        }
        .alert(item: $updateAlert) { alert in
            switch alert {
            case .upToDate:
                Alert(title: Text("You're Up to Date"),
                      message: Text("TempBox is the latest version available."))
            case .failed:
                Alert(title: Text("Couldn't Check for Updates"),
                      message: Text("Check your connection and try again."))
            }
        }
        .navigationTitle("General")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }

    private func checkForUpdates() {
        isCheckingForUpdate = true
        Task {
            let outcome = await VersionCheckService.shared.check(.manual)
            isCheckingForUpdate = false
            switch outcome {
            case .updateAvailable(let info): availableUpdate = info
            case .upToDate: updateAlert = .upToDate
            case .failed: updateAlert = .failed
            case .skipped: break
            }
        }
    }
}
