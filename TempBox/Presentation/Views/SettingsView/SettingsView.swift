//
//  SettingsView.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import SwiftUI

struct SettingsView: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(SettingsViewModel.self) private var settingsViewModel
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var iapManager: IAPManager

    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        @Bindable var settingsViewModel = settingsViewModel
        Group {
#if os(macOS)
            MacOSSettings()
#elseif os(iOS)
            if DeviceType.isIphone {
                IOSSettings()
            } else {
                NavigationView {
                    IOSSettings()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    dismiss()
                                }
                            }
                        }
                }
            }
#endif
        }
        .accentColor(appStore.accentColor(colorScheme: colorScheme))
#if os(macOS)
        .modifier(SettingsAlerts(deleteArchivedAddresses: deleteArchivedAddresses))
#endif
    }

#if os(macOS)
    @ViewBuilder
    private func MacOSSettings() -> some View {
        NavigationSplitView {
            NavigationListBuilder()
        } detail: {
            switch settingsViewModel.selectedSetting {
            case .general:
                GeneralSettingsView()
            case .importPage:
                ImportAddressesView()
            case .exportPage:
                ExportAddressesView()
            case .appIconPage:
                EmptyView()
            case .appColorPage:
                EmptyView()
            case .tipJarPage:
                TipJarView()
            case .archive:
                ArchiveView()
            case .aboutPage:
                AboutView()
            case .folders:
                ManageFoldersView()
#if DEBUG
            case .developer:
                DeveloperSettingsView()
#endif
            }
        }
        .frame(minWidth: 700, minHeight: 400)
    }
    
    @ViewBuilder
    private func NavigationListBuilder() -> some View {
        let selectionBinding = Binding(get: {
            settingsViewModel.selectedSetting
        }, set: { newValue in
            DispatchQueue.main.async {
                settingsViewModel.selectedSetting = newValue
            }
        })
        List(selection: selectionBinding) {
            NavigationLink(value: SettingPage.general) {
                Label("General", systemImage: "gearshape")
            }
            
            NavigationLink(value: SettingPage.importPage) {
                Label("Import Addresses", systemImage: "square.and.arrow.down")
            }
            NavigationLink(value: SettingPage.exportPage) {
                Label("Export Addresses", systemImage: "square.and.arrow.up")
            }
            NavigationLink(value: SettingPage.archive) {
                Label("Archived Addresses", systemImage: "archivebox")
            }
            NavigationLink(value: SettingPage.folders) {
                Label("Manage Folders", systemImage: "folder")
            }
            
            Text("")
            NavigationLink(value: SettingPage.tipJarPage) {
                Label {
                    Text("Tip Jar")
                } icon: {
                    Text(Locale.current.currencySymbol ?? "$")
                }
            }
            NavigationLink(value: SettingPage.aboutPage) {
                Label("About TempBox", systemImage: "info.circle")
            }
#if DEBUG
            NavigationLink(value: SettingPage.developer) {
                Label("Developer", systemImage: "hammer")
            }
#endif
        }
        .listStyle(.sidebar)
        .navigationTitle("Settings")
        .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 280)
        .onChange(of: settingsViewModel.selectedSetting, { oldValue, newValue in
            settingsViewModel.handleNavigationChange(oldValue, newValue)
        })
        .toolbar(content: MacOSToolbarBuilder)
    }
    
    @ToolbarContentBuilder
    private func MacOSToolbarBuilder() -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") {
                settingsViewModel.goBack()
            }
            .disabled(settingsViewModel.backButtonDisabled)
            Button("Forward", systemImage: "chevron.right") {
                settingsViewModel.goForward()
            }
            .disabled(settingsViewModel.forwardBtnDisabled)
        }
    }

#endif
    
#if os(iOS)
    @ViewBuilder
    private func IOSSettings() -> some View {
        let accentColor = appStore.accentColor(colorScheme: colorScheme)
        List {
            Section {
                NavigationLink {
                    GeneralSettingsView()
                } label: {
                    Label("General", systemImage: "gearshape")
                }
            }
            
            Section {
                NavigationLink {
                    withSettingsAlerts(ImportAddressesView())
                } label: {
                    Label("Import Addresses", systemImage: "square.and.arrow.down")
                }
                NavigationLink {
                    withSettingsAlerts(ExportAddressesView())
                } label: {
                    Label("Export Addresses", systemImage: "square.and.arrow.up")
                }
            }
            
            Section {
                NavigationLink {
                    withSettingsAlerts(ArchiveView())
                } label: {
                    Label("Archived Addresses", systemImage: "archivebox")
                }
                NavigationLink {
                    ManageFoldersView()
                } label: {
                    Label("Manage Folders", systemImage: "folder")
                }
            }
            
            Section {
                NavigationLink {
                    AppIconView()
                } label: {
                    Label("App Icon", systemImage: "command")
                }
                NavigationLink {
                    AppColorView()
                } label: {
                    Label("Accent Color", systemImage: "paintpalette")
                }
                NavigationLink {
                    TipJarView()
                } label: {
                    Label {
                        Text("Tip Jar")
                    } icon: {
                        Text(Locale.current.currencySymbol ?? "$")
                            .padding(7)
                            .background(accentColor.opacity(0.2))
                            .foregroundColor(accentColor)
                            .clipShape(Circle())
                            .frame(height: 20)
                    }
                }
            }
            
            Section {
                NavigationLink {
                    AboutView()
                } label: {
                    Label("About TempBox", systemImage: "info.circle")
                }
            }
#if DEBUG
            Section {
                NavigationLink {
                    DeveloperSettingsView()
                } label: {
                    Label("Developer", systemImage: "hammer")
                }
            }
#endif
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
    }
#endif
    

    /// On iOS the alerts must sit on the pushed page: an alert on this root view is not presented while a
    /// child page is on screen, only after navigating back.
    private func withSettingsAlerts<Content: View>(_ content: Content) -> some View {
        content.modifier(SettingsAlerts(deleteArchivedAddresses: deleteArchivedAddresses))
    }

    private func deleteArchivedAddresses() async {
        if settingsViewModel.selectedArchivedAddresses.isEmpty {
            settingsViewModel.showAlert(with: "Select addresses to delete.")
            return
        }

        var failures = 0
        for address in settingsViewModel.selectedArchivedAddresses {
            if await addressStore.deleteAddressFromServer(address) != nil { failures += 1 }
        }

        settingsViewModel.selectedArchivedAddresses.removeAll()
        if failures > 0 {
            settingsViewModel.showAlert(with: "\(failures) address(es) could not be deleted from the server and were kept. Try again later.")
        }
    }
}

/// The confirmation and error alerts shared by the settings pages.
private struct SettingsAlerts: ViewModifier {
    @Environment(SettingsViewModel.self) private var settingsViewModel
    let deleteArchivedAddresses: () async -> Void

    func body(content: Content) -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        content
            .alert("Alert", isPresented: $settingsViewModel.showArchAddrDeleteConf, actions: {
                Button("Cancel", role: .cancel) {}
                Button("Yes", role: .destructive) {
                    Task { await deleteArchivedAddresses() }
                }
            }, message: {
                Text("Are you sure you want to delete selected address\(settingsViewModel.selectedArchivedAddresses.count < 2 ? "" : "s")? This action is irreversible. Ones deleted, this address and the associated messages can not be restored.")
            })
            .alert("Alert", isPresented: $settingsViewModel.showErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(settingsViewModel.errorMessage)
            }
    }
}
