//
//  GeneralSettingsView.swift
//  TempBox
//

import SwiftUI
import SwiftData

struct GeneralSettingsView: View {
    @Environment(AppStore.self) private var appStore
    @Environment(AddressStore.self) private var addressStore

    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted },
           sort: \Address.createdAt, order: .reverse)
    private var addresses: [Address]

    /// The user's choice while the global setting is on. Nil until they make one.
    @State private var isExpanded: Bool?

    @State private var isCheckingForUpdate = false
    @State private var availableUpdate: VersionCheckService.ReturnResult?
    @State private var updateAlert: UpdateAlert?

    private enum UpdateAlert: String, Identifiable {
        case upToDate, failed
        var id: String { rawValue }
    }

    /// Always collapsed while the global setting is off.
    private var expansion: Binding<Bool> {
        Binding {
            appStore.loadRemoteImages && (isExpanded ?? true)
        } set: { newValue in
            if appStore.loadRemoteImages { isExpanded = newValue }
        }
    }

    var body: some View {
        @Bindable var appStore = appStore
        Form {
            Section {
                DisclosureGroup(isExpanded: expansion) {
                    if addresses.isEmpty {
                        rowDivider(isFirst: true)
                        Text("No addresses")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(addresses) { address in
                        rowDivider(isFirst: address.id == addresses.first?.id)
                        addressToggle(address)
                    }
                } label: {
                    Toggle("Show Images in Emails", isOn: $appStore.loadRemoteImages)
                }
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
            AppUpdateView(appInfo: info, forcedUpdate: false)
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
        // Turning the setting on always opens the list.
        .onChange(of: appStore.loadRemoteImages) { isExpanded = nil }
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

    /// macOS draws no separators inside a disclosure group; iOS already does.
    @ViewBuilder
    private func rowDivider(isFirst: Bool) -> some View {
#if os(macOS)
        // The first one also spaces the list from the global switch.
        Divider()
            .padding(.top, isFirst ? 8 : 0)
#endif
    }

    private func addressToggle(_ address: Address) -> some View {
        Toggle(isOn: Binding {
            !address.blocksRemoteImages
        } set: { isOn in
            address.blocksRemoteImages = !isOn
            addressStore.updateAddress(address)
        }) {
            Text(address.ifNameElseAddress)
            if !address.ifNameThenAddress.isEmpty {
                Text(address.ifNameThenAddress)
            }
        }
    }
}
