//
//  MessageDetailView+iOS.swift
//  TempBox
//

#if os(iOS)
import SwiftUI
import SwiftData

/// iPhone and iPad. The email runs under the bars, so the toolbars float over it.
struct MessageDetailIOS: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var webViewController: WebViewController
    @Environment(\.colorScheme) private var colorScheme

    let message: Message

    var body: some View {
        @Bindable var appStore = appStore
        @Bindable var messageDetailController = messageDetailController
        VStack(alignment: .leading, spacing: 0) {
            MessageContentView(message: message)
                .id(message.remoteId)
        }
        .modifier(MessageDetailChrome(message: message))
        // The subject is in the page. The principal item below shows it in the bar once it has
        // scrolled away; the title itself stays for accessibility and is covered by that item.
        .navigationTitle(message.subject)
        .navigationBarTitleDisplayMode(.inline)
        // Transparent at rest, so the email shows behind the bar; a background once it scrolls.
        .toolbarBackgroundVisibility(webViewController.isScrolled ? .visible : .hidden, for: .navigationBar)
        .animation(.easeInOut(duration: 0.2), value: webViewController.isScrolled)
        // Emails opened with the previous/next buttons count as read once they stay open. A quick
        // tap to the next email cancels this, so skipped emails stay unread.
        .task(id: message.remoteId) {
            try? await Task.sleep(for: WindowState.neighborReadDelay)
            guard !Task.isCancelled else { return }
            windowState.markSeenIfStillOpen(remoteId: message.remoteId)
        }
        .toolbar(content: {
            ToolbarItem(placement: .principal) {
                let show = webViewController.isSubjectHidden
                Text(message.subject)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(show ? 1 : 0)
                    .offset(y: show ? 0 : 8)
                    .animation(.easeOut(duration: 0.25), value: show)
                    .accessibilityHidden(!show)
            }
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
        .preferredColorScheme(appStore.webViewColorScheme == .system ? nil : emailColorScheme(for: appStore, system: colorScheme))
    }
}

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

