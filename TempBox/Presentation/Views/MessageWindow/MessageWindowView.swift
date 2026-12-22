//
//  MessageWindowView.swift
//  TempBox
//
//  One email in its own window (macOS). Opened by double-clicking a message.
//

#if os(macOS)
import SwiftUI
import SwiftData

/// Identifies the email of a window. Ids only, so it can be saved and restored.
struct MessageWindowValue: Codable, Hashable {
    let remoteId: String
    let addressId: String

    static let windowId = "message"
}

/// Owns everything that must differ from one window to another, like `WindowRoot`.
struct MessageWindowRoot: View {
    let value: MessageWindowValue

    @Environment(AddressStore.self) private var addressStore
    @State private var windowState: WindowState
    @State private var messagesViewModel = MessagesViewModel()
    @State private var messageDetailViewModel = MessageDetailViewModel()
    @StateObject private var webViewController = WebViewController()

    init(value: MessageWindowValue, store: AddressStore) {
        self.value = value
        _windowState = State(initialValue: WindowState(store: store))
    }

    var body: some View {
        MessageWindowView(value: value)
            .environment(windowState)
            .environment(messagesViewModel)
            .environment(messageDetailViewModel)
            .environmentObject(webViewController)
            .focusedSceneObject(webViewController)
            // Safe to repeat. Needed when the app starts with only email windows restored.
            .task { await addressStore.start() }
    }
}

private struct MessageWindowView: View {
    let value: MessageWindowValue

    @Environment(\.dismiss) private var dismiss
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(MessagesViewModel.self) private var messagesViewModel
    @Query private var messages: [Message]
    /// The selection was made, so a later empty selection means the email was removed.
    @State private var didSelect = false

    init(value: MessageWindowValue) {
        self.value = value
        let id = value.remoteId
        _messages = Query(filter: #Predicate<Message> { $0.remoteId == id })
    }

    private var message: Message? { messages.first { $0.addressId == value.addressId } }

    var body: some View {
        @Bindable var messagesViewModel = messagesViewModel

        Group {
            if let message {
                MessageDetailView()
                    .navigationTitle(message.subject)
                    .navigationSubtitle(message.senderDisplay)
                    .toolbar { MessageDetailToolbar() }
                    .task(id: message.persistentModelID) { select(message) }
            } else {
                ContentUnavailableView(
                    "Email Not Found",
                    systemImage: "envelope.badge.shield.half.filled",
                    description: Text("This email is no longer available.")
                )
            }
        }
        .frame(minWidth: 440, minHeight: 300)
        .alert("Alert!", isPresented: $messagesViewModel.showDeleteMessageAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    guard let toDelete = messagesViewModel.selectedMessForDeletion else { return }
                    messagesViewModel.selectedMessForDeletion = nil
                    await addressStore.deleteMessage(message: toDelete)
                }
            }
        } message: {
            Text("Are you sure you want to delete this message?")
        }
        // Deleted here, in another window, or with its address.
        .onChange(of: windowState.selectedMessage == nil) { _, isNil in
            if isNil && didSelect { dismiss() }
        }
    }

    /// The address first: choosing an address clears the message.
    private func select(_ message: Message) {
        guard !didSelect, let address = addressStore.address(id: message.addressId) else { return }
        windowState.selectedAddress = address
        windowState.selectedMessage = message
        didSelect = true
    }
}
#endif
