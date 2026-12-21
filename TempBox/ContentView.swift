//
//  ContentView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.openWindow) var openWindow
    @Environment(AddressStore.self) private var addressStore
    @Environment(AddressesViewModel.self) private var addressesViewModel
    @Environment(SettingsViewModel.self) private var settingsViewModel
    @Environment(MessagesViewModel.self) private var messagesViewModel
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var webViewController: WebViewController

    /// Once data from Flutter has been migrated successfully to SwiftData, set this to true
    @AppStorage("didMigrateData") private var didMigrateData: Bool = false
    /// Launches on which the legacy import failed for some addresses; after the limit the migration stops retrying.
    @AppStorage("legacyMigrationAttempts") private var legacyMigrationAttempts: Int = 0
    @State private var isMigratingLegacyData = false
    static let maxMigrationAttempts = 3

    var body: some View {
        @Bindable var appStore = appStore

        Group {
#if os(iOS)
            Group {
                if DeviceType.isIphone {
                    IPhoneNavigtionBuilder()
                } else {
                    IPadNavigationBuilder()
                }
            }
            .onAppear(perform: handleDataImport)
#elseif os(macOS)
            MacNavigationBuilder()
#endif
        }
        .sheet(isPresented: $appStore.showOnboarding, onDismiss: {
            Task(operation: appStore.performDisclaimerCheck)
        }, content: {
            OnboardingView(tint: .accentColor, onContinue: appStore.hideOnboardingSheet)
        })
        .sheet(isPresented: $appStore.showDisclaimer, content: {
            DisclaimerView(tint: .accentColor, onAccept: appStore.hideDisclaimerSheet)
        })
        .onAppear {
            Task(operation: appStore.prfomrOnbordingCheck)
        }
    }
}

// MARK: - Navigation View Builders
extension ContentView {
#if os(iOS)
    @ViewBuilder
    private func IPhoneNavigtionBuilder() -> some View {
        @Bindable var appStore = appStore

        NavigationStack(path: $appStore.path) {
            AddressesView()
                .navigationDestination(for: Address.self) { address in
                    if address.id == KUnifiedInboxId || addressStore.showUnifiedInbox {
                        UnifiedMessagesView()
                    } else {
                        MessagesView()
                    }
                }
                .navigationDestination(for: Message.self) { message in
                    MessageDetailView()
                }
        }
    }

    @ViewBuilder
    private func IPadNavigationBuilder() -> some View {
        @Bindable var appStore = appStore

        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            AddressesView()
        } detail: {
            NavigationStack(path: $appStore.path) {
                Group {
                    if let safeAddress = addressStore.selectedAddress,
                       safeAddress.id == KUnifiedInboxId,
                       addressStore.showUnifiedInbox {
                        UnifiedMessagesView()
                    } else {
                        MessagesView()
                    }
                }
                .navigationDestination(for: Message.self) { message in
                    MessageDetailView()
                }
            }
        }
    }

#elseif os(macOS)
    @ViewBuilder
    private func MacNavigationBuilder() -> some View {
        @Bindable var appStore = appStore
        @Bindable var messagesViewModel = messagesViewModel
        @Bindable var messageDetailController = messageDetailController

        NavigationSplitView {
            VStack(spacing: 0) {
                AddressesView()
                Divider()
                NewAddressBtn()
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 195, max: 340)
            .toolbar(content: MacOSAddressesToolbar)
        } content: {
            Group {
                if let safeAddress = addressStore.selectedAddress {
                    if safeAddress.id == KUnifiedInboxId || addressStore.showUnifiedInbox {
                        UnifiedMessagesView()
                    } else {
                        MessagesView()
                    }
                } else {
                    List { Text("Please select an address") }
                }
            }
            .toolbar(content: MacOSMessagesToolbar)
            .navigationSplitViewColumnWidth(min: 320, ideal: 320, max: 400)
        } detail: {
            MessageDetailView()
                .navigationSplitViewColumnWidth(min: 440, ideal: 740)
                .toolbar(content: MacOSMessageDetailToolbar)
        }
    }
#endif
}

// MARK: - MacOS Toolbar builders
#if os(macOS)
extension ContentView {
    @ToolbarContentBuilder
    private func MacOSMessageDetailToolbar() -> some ToolbarContent {
        @Bindable var appStore = appStore
        @Bindable var messageDetailController = messageDetailController

        ToolbarItemGroup {
            Button {
                if let message = addressStore.selectedMessage {
                    Task {
                        await addressStore.updateMessageSeenStatus(messageData: message)
                    }
                }
            } label: {
                if let message = addressStore.selectedMessage {
                    Label(message.isSeen ? "Mark as unread" : "Mark as read", systemImage: message.isSeen ? "envelope.badge" : "envelope.open")
                } else {
                    Label("Mark as read/unread", systemImage: "envelope.badge")
                }
            }
            .help("Mark as read/unread")
            .disabled(addressStore.selectedAddress == nil || addressStore.selectedMessage == nil)

            Button(role: .destructive) {
                messagesViewModel.showDeleteMessageAlert = true
                messagesViewModel.selectedMessForDeletion = addressStore.selectedMessage!
            } label: {
                Label("Delete message", systemImage: "trash")
            }
            .help("Delete message")
            .disabled(addressStore.selectedAddress == nil || addressStore.selectedMessage == nil)

            Menu {
                Picker("Email appearance", selection: $appStore.webViewAppearence) {
                    Label(WebViewColorScheme.light.displayName, systemImage: "sun.max")
                        .tag(WebViewColorScheme.light.rawValue)
                    Label(WebViewColorScheme.dark.displayName, systemImage: "moon.stars")
                        .tag(WebViewColorScheme.dark.rawValue)
                    Label(WebViewColorScheme.system.displayName, systemImage: "iphone.gen2")
                        .tag(WebViewColorScheme.system.rawValue)
                }
                .pickerStyle(.inline)
                Divider()
                if let message = addressStore.selectedMessage,
                   !messageDetailController.showsRemoteImages(
                    for: message, global: appStore.loadRemoteImages, store: addressStore) {
                    Button("Show Images", systemImage: "photo") {
                        messageDetailController.imagesShownForMessageId = message.remoteId
                    }
                    .help("Show images in this email")
                }
                Button("Message Information", systemImage: "info.circle") {
                    messageDetailController.showMessageInfoSheet = true
                }
                .help("Show message information")
                Divider()
                Button("Share", systemImage: "square.and.arrow.up") {
                    messageDetailController.showShareEmailSheet = true
                }
                .help("Share email")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .disabled(addressStore.selectedAddress == nil || addressStore.selectedMessage == nil)

            if let selectedMessage = addressStore.selectedMessage, selectedMessage.hasAttachments {
                Button("Show attachments", systemImage: "paperclip") {
                    messageDetailController.showAttachmentsSheet = true
                }
                .help("Show attachments")
            }
        }
    }

    @ToolbarContentBuilder
    private func MacOSMessagesToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                addressesViewModel.selectedAddForInfoSheet = addressStore.selectedAddress!
                addressesViewModel.isAddressInfoSheetOpen = true
            } label: {
                Label("Address Info", systemImage: "info.circle")
            }
            .help("Address Information")
            .disabled(addressStore.selectedAddress == nil || addressStore.selectedAddress?.id == KUnifiedInboxId || addressStore.showUnifiedInbox)

            Button {
                Task {
                    if addressStore.selectedAddress?.id == KUnifiedInboxId || addressStore.showUnifiedInbox {
                        await addressStore.fetchAddresses()
                    } else {
                        await addressStore.fetchMessages(for: addressStore.selectedAddress!)
                    }
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise.circle")
            }
            .help("Refresh messages")
            .disabled(addressStore.selectedAddress == nil)

            Menu {
                Button {
                    Task {
                        await addressStore.toggleArchiveStatus(addressStore.selectedAddress!)
                    }
                } label: {
                    Label("Archive Address", systemImage: "archivebox")
                }
                .help("Archive address")
                Button(role: .destructive) {
                    addressesViewModel.showDeleteAddressAlert = true
                    addressesViewModel.selectedAddForDeletion = addressStore.selectedAddress!
                } label: {
                    Label("Delete Address", systemImage: "trash")
                }
                .help("Delete address")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .disabled(addressStore.selectedAddress == nil || addressStore.selectedAddress?.id == KUnifiedInboxId || addressStore.showUnifiedInbox)
        }
    }

    @ToolbarContentBuilder
    private func MacOSAddressesToolbar() -> some ToolbarContent {
        ToolbarItem {
            Button {
                openWindow(id: "settings")
            } label: {
                Label("Settings", systemImage: "gear")
            }
            .help("Open settings")
        }
    }
}

struct NewAddressBtn: View {
    @Environment(AddressesViewModel.self) private var addressesViewModel

    @State private var isHovering: Bool = false

    var body: some View {
        @Bindable var addressesViewModel = addressesViewModel

        VStack(alignment: .center, spacing: 10) {
            HStack {
                Button(action: addressesViewModel.openNewAddressSheet) {
                    HStack(alignment: .center, spacing: 2) {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(.primary)
                        Text("New Address")
                            .foregroundStyle(.primary)
                            .padding(.leading, 4)
                            .lineLimit(1)
                    }
                    .foregroundStyle(isHovering ? Color.primary : Color.gray)
                    .onHover(perform: { value in
                        isHovering = value
                    })
                }
                .keyboardShortcut("N", modifiers: .command)
                .buttonStyle(.plain)

                Spacer()

                Button(action: addressesViewModel.openNewFolderSheet) {
                    Image(systemName: "folder.badge.plus")
                        .foregroundStyle(Color.accentColor)
                }
                .keyboardShortcut("F", modifiers: .command)
                .buttonStyle(.plain)
            }

            MarkdownLinkText(markdownText: "Powered by [mail.tm](https://www.mail.tm)")
                .font(.caption2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}
#endif

// MARK: - Import data from old app version
#if os(iOS)
extension ContentView {
    /// Imports the legacy export file once. The migration is only marked done when it can no longer help:
    /// nothing to import, the file is unreadable, every address imported, or after `maxMigrationAttempts` launches.
    /// A failed login (for example while offline) is retried on the next launch.
    private func handleDataImport() {
        guard !didMigrateData, !isMigratingLegacyData else { return }

        let fileURL: URL
        do {
            fileURL = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("TempBoxExportMAJOR.txt")
        } catch {
            print("Legacy import: \(error.localizedDescription)")
            didMigrateData = true
            return
        }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            didMigrateData = true
            return
        }
        guard let data = try? Data(contentsOf: fileURL), let content = String(data: data, encoding: .utf8) else {
            print("Legacy import: unable to read the file.")
            didMigrateData = true
            return
        }
        let (v1Data, _, message) = ImportExportService.decodeDataForImport(from: content)
        guard let v1Data else {
            print("Legacy import: \(message)")
            didMigrateData = true
            return
        }

        isMigratingLegacyData = true
        Task {
            let errors = await importAddresses(v1Data: v1Data)
            legacyMigrationAttempts += 1
            if errors.isEmpty || legacyMigrationAttempts >= Self.maxMigrationAttempts {
                didMigrateData = true
            }
            if !errors.isEmpty { print("Legacy import: \(errors.count) address(es) failed: \(errors.values)") }
            isMigratingLegacyData = false
        }
    }

    /// Returns the failures keyed by address id. Addresses already in the library are not failures.
    private func importAddresses(v1Data: ExportVersionOne) async -> [String: String] {
        var errorMap: [String: String] = [:]
        await withTaskGroup(of: (String, String?).self) { group in
            for address in v1Data.addresses {
                group.addTask {
                    let (status, message) = await addressStore.loginAndSave(v1Address: address)
                    let alreadyThere = message == "This address already exists."
                    return (address.id, status || alreadyThere ? nil : message)
                }
            }
            for await (id, message) in group {
                if let message { errorMap[id] = message }
            }
        }
        return errorMap
    }
}
#endif
