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
    @Environment(WindowState.self) private var windowState
    @Environment(AddressesViewModel.self) private var addressesViewModel
    @Environment(MessagesViewModel.self) private var messagesViewModel
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var webViewController: WebViewController

    var body: some View {
        @Bindable var appStore = appStore

        Group {
#if os(iOS)
            if DeviceType.isIphone {
                IPhoneNavigtionBuilder()
            } else {
                IPadNavigationBuilder()
            }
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
        @Bindable var windowState = windowState

        NavigationStack(path: $windowState.path) {
            AddressesView()
                .navigationDestination(for: Address.self) { address in
                    if address.id == KUnifiedInboxId || windowState.showUnifiedInbox {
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
        @Bindable var windowState = windowState

        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            AddressesView()
        } detail: {
            NavigationStack(path: $windowState.path) {
                Group {
                    if let safeAddress = windowState.selectedAddress,
                       safeAddress.id == KUnifiedInboxId,
                       windowState.showUnifiedInbox {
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
                if let safeAddress = windowState.selectedAddress {
                    if safeAddress.id == KUnifiedInboxId || windowState.showUnifiedInbox {
                        UnifiedMessagesView()
                    } else {
                        MessagesView()
                    }
                } else {
                    NoAddressSelectedView()
                }
            }
            .toolbar(content: MacOSMessagesToolbar)
            .navigationSplitViewColumnWidth(min: 320, ideal: 320, max: 400)
        } detail: {
            MessageDetailView()
                .navigationSplitViewColumnWidth(min: 440, ideal: 740)
                .toolbar { MessageDetailToolbar() }
        }
    }
#endif
}

// MARK: - MacOS Toolbar builders
#if os(macOS)
extension ContentView {
    @ToolbarContentBuilder
    private func MacOSMessagesToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                addressesViewModel.selectedAddForInfoSheet = windowState.selectedAddress!
                addressesViewModel.isAddressInfoSheetOpen = true
            } label: {
                Label("Address Info", systemImage: "info")
            }
            .help("Address Information")
            .disabled(windowState.selectedAddress == nil || windowState.selectedAddress?.id == KUnifiedInboxId || windowState.showUnifiedInbox)

            Button {
                Task {
                    if windowState.selectedAddress?.id == KUnifiedInboxId || windowState.showUnifiedInbox {
                        await addressStore.fetchAddresses()
                    } else {
                        await addressStore.fetchMessages(for: windowState.selectedAddress!)
                    }
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh messages")
            .disabled(windowState.selectedAddress == nil)

            Menu {
                Button {
                    Task {
                        await addressStore.toggleArchiveStatus(windowState.selectedAddress!)
                    }
                } label: {
                    Label("Archive Address", systemImage: "archivebox")
                }
                .help("Archive address")
                Button(role: .destructive) {
                    addressesViewModel.showDeleteAddressAlert = true
                    addressesViewModel.selectedAddForDeletion = windowState.selectedAddress!
                } label: {
                    Label("Delete Address", systemImage: "trash")
                }
                .help("Delete address")
            } label: {
                Image(systemName: "ellipsis")
            }
            .disabled(windowState.selectedAddress == nil || windowState.selectedAddress?.id == KUnifiedInboxId || windowState.showUnifiedInbox)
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

/// Toolbar of the email detail: used by the main window and by the single-message window.
struct MessageDetailToolbar: ToolbarContent {
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(MessagesViewModel.self) private var messagesViewModel
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var webViewController: WebViewController

    var body: some ToolbarContent {
        @Bindable var appStore = appStore
        @Bindable var messageDetailController = messageDetailController

        ToolbarItemGroup {
            Button {
                if let message = windowState.selectedMessage {
                    Task {
                        await addressStore.updateMessageSeenStatus(messageData: message)
                    }
                }
            } label: {
                if let message = windowState.selectedMessage {
                    Label(message.isSeen ? "Mark as unread" : "Mark as read", systemImage: message.isSeen ? "envelope.badge" : "envelope.open")
                } else {
                    Label("Mark as read/unread", systemImage: "envelope.badge")
                }
            }
            .help("Mark as read/unread")
            .disabled(windowState.selectedAddress == nil || windowState.selectedMessage == nil)

            Button(role: .destructive) {
                messagesViewModel.showDeleteMessageAlert = true
                messagesViewModel.selectedMessForDeletion = windowState.selectedMessage!
            } label: {
                Label("Delete message", systemImage: "trash")
            }
            .help("Delete message")
            .disabled(windowState.selectedAddress == nil || windowState.selectedMessage == nil)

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
                if let message = windowState.selectedMessage,
                   messageDetailController.canShowImages(
                    for: message, global: appStore.loadRemoteImages, store: addressStore) {
                    Button("Show Images", systemImage: "photo") {
                        messageDetailController.imagesShownForMessageId = message.remoteId
                    }
                    .help("Show images in this email")
                }
                Button("Find in Email", systemImage: "magnifyingglass") {
                    webViewController.showFind()
                }
                .help("Find text in this email")
                Button("Message Information", systemImage: "info") {
                    messageDetailController.showMessageInfoSheet = true
                }
                .help("Show message information")
                Divider()
                Button("Share", systemImage: "square.and.arrow.up") {
                    messageDetailController.showShareEmailSheet = true
                }
                .help("Share email")
            } label: {
                Image(systemName: "ellipsis")
            }
            .disabled(windowState.selectedAddress == nil || windowState.selectedMessage == nil)

            if let selectedMessage = windowState.selectedMessage, selectedMessage.hasAttachments {
                Button("Show attachments", systemImage: "paperclip") {
                    messageDetailController.showAttachmentsSheet = true
                }
                .help("Show attachments")
            }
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
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .buttonStyle(.plain)

                Spacer()

                Button(action: addressesViewModel.openNewFolderSheet) {
                    Image(systemName: "folder.badge.plus")
                        .foregroundStyle(Color.accentColor)
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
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
