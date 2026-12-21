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
        })
        .sheet(isPresented: $messageDetailController.showAttachmentsSheet, content: {
            AttachemntListView(message: message)
                .sheetAppearanceSetup(tint: accentColor)
        })
        .sheet(isPresented: $messageDetailController.showShareEmailSheet, content: {
            ShareMessageView()
                .sheetAppearanceSetup(tint: accentColor)
        })
#if os(iOS)
        .navigationTitle(message.subject)
        .navigationBarTitleDisplayMode(.inline)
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
                    if !messageDetailController.showsRemoteImages(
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
            }
        })
        .preferredColorScheme(emailColorScheme)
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

/// The only part of the detail screen that loads the message body.
private struct MessageContentView: View {
    @Environment(AddressStore.self) private var addressStore

    let message: Message
    @Query private var bodies: [MessageBody]

    init(message: Message) {
        self.message = message
        let id = message.remoteId
        _bodies = Query(filter: #Predicate<MessageBody> { $0.messageRemoteId == id })
    }

    private var displayHTML: String? {
        guard let body = bodies.first else { return nil }
        return EmailHTML.displayHTML(html: body.htmlString, text: body.text)
    }

    var body: some View {
        Group {
            if let html = displayHTML {
                MessageDetailWebView(message: message, html: html)
            } else {
                Spacer()
            }
            if addressStore.loadingCompleteMessage {
                EmptyView()
            }
        }
        .task {
            await addressStore.fetchCompleteMessage(of: message)
        }
    }
}

struct EmptyView: View {
    var body: some View {
        VStack {
            Spacer()
            ProgressView()
                .frame(width: 25, height: 25)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
