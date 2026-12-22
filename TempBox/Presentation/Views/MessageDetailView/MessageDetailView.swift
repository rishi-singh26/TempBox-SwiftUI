//
//  MessageDetailView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI
import SwiftData

struct MessageDetailView: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var webViewController: WebViewController

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        if windowState.selectedAddress != nil, let safeMessage = windowState.selectedMessage {
            MessageViewBuilder(message: safeMessage)
        } else {
            if windowState.selectedAddress == nil {
                NoAddressSelectedView()
            } else {
                ContentUnavailableView(
                    "No Message Selected",
                    systemImage: "envelope.open",
                    description: Text("Select a message to read it.")
                )
            }
        }
    }

    @ViewBuilder
    private func MessageViewBuilder(message: Message) -> some View {
        @Bindable var messageDetailController = messageDetailController
        @Bindable var appStore = appStore
        let accentColor = appStore.accentColor(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            MessageContentView(message: message)
                .id(message.remoteId)
        }
        .background(Color(hex: emailColorScheme == .dark ? "#1a1a1a" : "#ffffff"))
        // "Show Images" lasts only while this email stays open.
        .onChange(of: message.remoteId) { messageDetailController.imagesShownForMessageId = nil }
        .onDisappear { messageDetailController.imagesShownForMessageId = nil }
        .sheet(isPresented: $messageDetailController.showMessageInfoSheet, content: {
            MessageInfoView(message: message)
                .sheetAppearanceSetup(tint: accentColor)
                .presentationDetents([.fraction(0.45), .large])
        })
        .sheet(isPresented: $messageDetailController.showAttachmentsSheet, content: {
            AttachemntListView(message: message)
                .sheetAppearanceSetup(tint: accentColor)
                .presentationDetents([.medium, .large])
        })
        .sheet(isPresented: $messageDetailController.showShareEmailSheet, content: {
            ShareMessageView()
                .sheetAppearanceSetup(tint: accentColor)
                .presentationDetents([.medium, .large])
        })
#if os(iOS)
        .navigationTitle(message.subject)
        .navigationBarTitleDisplayMode(.inline)
        // Emails opened with the previous/next buttons count as read once they stay open. A quick
        // tap to the next email cancels this, so skipped emails stay unread.
        .task(id: message.remoteId) {
            try? await Task.sleep(for: WindowState.neighborReadDelay)
            guard !Task.isCancelled else { return }
            windowState.markSeenIfStillOpen(remoteId: message.remoteId)
        }
        .toolbar(content: {
            ToolbarItemGroup {
                if let selectedMessage = windowState.selectedMessage,
                   selectedMessage.id == message.id,
                   selectedMessage.hasAttachments {
                    Button("Show attachments", systemImage: "paperclip") {
                        messageDetailController.showAttachmentsSheet = true
                    }
                    .help("Show attachments list")
                }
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
                    if messageDetailController.canShowImages(
                        for: message, global: appStore.loadRemoteImages, store: addressStore) {
                        Button("Show Images", systemImage: "photo") {
                            messageDetailController.imagesShownForMessageId = message.remoteId
                        }
                        .help("Show images in this email")
                    }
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
            }
            ToolbarItemGroup(placement: .bottomBar) {
                MessageNavigationButtons(message: message)
                Spacer()
                Button("Find in Email", systemImage: "magnifyingglass") {
                    webViewController.showFind()
                }
                .help("Find text in this email")
            }
        })
        // Only when the user chose a theme; pinning the system one would ignore later system changes.
        .preferredColorScheme(appStore.webViewColorScheme == .system ? nil : emailColorScheme)
#endif
    }

    private var emailColorScheme: ColorScheme {
        switch appStore.webViewColorScheme {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            return colorScheme
        }
    }
}

#if os(iOS)
/// Previous (newer) and next (older) email of the list the user came from.
private struct MessageNavigationButtons: View {
    @Environment(WindowState.self) private var windowState
    @Environment(MessagesViewModel.self) private var messagesViewModel
    @Environment(\.modelContext) private var modelContext

    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted })
    private var addresses: [Address]
    @Query private var mailboxStates: [MailboxState]

    let message: Message

    /// What the disabled state depends on. The lookup runs again only when one of these changes,
    /// not on every database write (sync, read marks).
    private struct LookupKey: Hashable {
        let remoteId: String
        let receivedAt: Date
        let accountIds: [String]
        let search: String
        /// A new or removed email can add or remove a neighbor.
        let totalCount: Int
    }

    @State private var hasPrevious = false
    @State private var hasNext = false

    private var lookupKey: LookupKey {
        let ids = accountIds(for: message)
        return LookupKey(remoteId: message.remoteId, receivedAt: message.receivedAt, accountIds: ids,
                         search: messagesViewModel.debouncedSearchText,
                         totalCount: mailboxStates.filter { ids.contains($0.addressId) }.reduce(0) { $0 + $1.totalCount })
    }

    var body: some View {
        Group {
            Button("Previous Email", systemImage: "chevron.up") { step(.previous) }
                .disabled(!hasPrevious)
                .help("Show the previous email")
            Button("Next Email", systemImage: "chevron.down") { step(.next) }
                .disabled(!hasNext)
                .help("Show the next email")
        }
        .labelStyle(.iconOnly)
        .task(id: lookupKey) {
            hasPrevious = neighbor(of: message, .previous) != nil
            hasNext = neighbor(of: message, .next) != nil
        }
    }

    private func accountIds(for message: Message) -> [String] {
        windowState.showUnifiedInbox ? addresses.map(\.id) : [message.addressId]
    }

    private func neighbor(of message: Message, _ direction: MessageListQuery.Direction) -> Message? {
        MessageListQuery.neighborMessage(
            of: message, direction: direction, accountIds: accountIds(for: message),
            search: messagesViewModel.debouncedSearchText, in: modelContext)
    }

    /// Starts from the email that is selected right now, not the one drawn last, so two quick
    /// taps move two emails. The view of the skipped email is gone, which cancels its loading.
    private func step(_ direction: MessageListQuery.Direction) {
        guard let current = windowState.selectedMessage,
              let target = neighbor(of: current, direction) else { return }
        windowState.selectNeighbor(target)
    }
}
#endif

/// The only part of the detail screen that loads the message body.
private struct MessageContentView: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(\.isNetworkConnected) private var isNetworkConnected

    let message: Message
    @Query private var bodies: [MessageBody]
    @State private var loadError: Error?
    @State private var attempt = 0

    init(message: Message) {
        self.message = message
        let id = message.remoteId
        _bodies = Query(filter: #Predicate<MessageBody> { $0.messageRemoteId == id })
    }

    /// A new value starts a new load: retrying, or the connection coming back.
    private struct LoadKey: Hashable {
        let attempt: Int
        let isConnected: Bool
    }

    var body: some View {
        content
            .task(id: LoadKey(attempt: attempt, isConnected: isNetworkConnected == true)) {
                await load()
            }
    }

    @ViewBuilder
    private var content: some View {
        if let body = bodies.first {
            MessageDetailWebView(message: message, body: body)
        } else if message.isRemovedFromRemote || isNotFound {
            ContentUnavailableView(
                "No Longer Available",
                systemImage: "envelope.badge.shield.half.filled",
                description: Text("This email was removed from the server.")
            )
        } else if let loadError {
            ContentUnavailableView {
                Label("Couldn't Load Email", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError.localizedDescription)
            } actions: {
                Button("Retry") { attempt += 1 }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var isNotFound: Bool {
        if case MailTMError.notFound? = loadError { return true }
        return false
    }

    private func load() async {
        guard bodies.isEmpty else { return }
        do {
            try await addressStore.fetchCompleteMessage(of: message)
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { loadError = error }
        }
    }
}
