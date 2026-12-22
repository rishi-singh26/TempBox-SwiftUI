//
//  MessageDetailView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI
import SwiftData

struct MessageDetailView: View {
    @Environment(WindowState.self) private var windowState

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
#if os(iOS)
        MessageDetailIOS(message: message)
#else
        MessageDetailMac(message: message)
#endif
    }
}

/// Email theme the user chose; `system` follows the environment.
func emailColorScheme(for appStore: AppStore, system: ColorScheme) -> ColorScheme {
    switch appStore.webViewColorScheme {
    case .dark: return .dark
    case .light: return .light
    case .system: return system
    }
}

/// What both platforms share: the email's background and the three sheets.
struct MessageDetailChrome: ViewModifier {
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    @Environment(AppStore.self) private var appStore
    @Environment(\.colorScheme) private var colorScheme
    let message: Message

    func body(content: Content) -> some View {
        @Bindable var messageDetailController = messageDetailController
        let accentColor = appStore.accentColor(colorScheme: colorScheme)
        content
            .background(Color(hex: emailColorScheme(for: appStore, system: colorScheme) == .dark ? "#1a1a1a" : "#ffffff"))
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
    }
}

/// The only part of the detail screen that loads the message body.
struct MessageContentView: View {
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
