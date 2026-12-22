//
//  MessageDetailWebView.swift
//  TempBox
//
//  Created by Rishi Singh on 28/03/26.
//

import SwiftUI

struct MessageDetailWebView: View {
    @Environment(\.colorScheme) private var appearance
    @EnvironmentObject private var webViewController: WebViewController
    @Environment(AppStore.self) private var appStore
    @Environment(AddressStore.self) private var addressStore
    @Environment(MessageDetailViewModel.self) private var messageDetailController
    
    var message: Message
    var emailBody: MessageBody
    @State private var page: String?

    init(message: Message, body: MessageBody) {
        self.message = message
        self.emailBody = body
    }

    /// The page is rebuilt only when one of these changes, not on every redraw.
    private struct PageKey: Hashable {
        let messageId: String
        let fetchedAt: Date
        let allowImages: Bool
    }

    private var pageKey: PageKey {
        PageKey(messageId: message.remoteId, fetchedAt: emailBody.fetchedAt,
                allowImages: messageDetailController.showsRemoteImages(
                    for: message, global: appStore.loadRemoteImages, store: addressStore))
    }

    var body: some View {
        VStack(spacing: 0) {
            if appStore.showImagesBlockedBanner,
               messageDetailController.canShowImages(
                for: message, global: appStore.loadRemoteImages, store: addressStore) {
                ImagesBlockedBar {
                    messageDetailController.imagesShownForMessageId = message.remoteId
                }
            }
#if os(macOS)
            if webViewController.isFindVisible {
                EmailFindBar()
            }
#endif
            Group {
                if let page {
                    WebView(html: page, documentId: message.remoteId, appearance: emailColorScheme,
                            inlineImages: inlineImages, controller: webViewController)
                } else {
                    Color.clear
                }
            }
        }
        .onAppear { webViewController.hasDocument = true }
        .onDisappear {
            webViewController.hasDocument = false
            webViewController.closeFind()
        }
        .task(id: pageKey) {
            let hasImages = EmailHTML.hasRemoteImages(emailBody.htmlString)
            if hasImages {
                messageDetailController.messageIdsWithRemoteImages.insert(message.remoteId)
            } else {
                messageDetailController.messageIdsWithRemoteImages.remove(message.remoteId)
            }
            page = EmailHTML.document(html: emailBody.htmlString, text: emailBody.text,
                                      senderName: message.senderName, senderAddress: message.senderAddress,
                                      subject: message.subject, dateText: message.createdAtFormatted,
                                      allowRemoteImages: pageKey.allowImages)
        }
    }

    private var inlineImages: InlineImageSource {
        let accountId = message.addressId
        let store = addressStore
        return InlineImageSource(attachments: emailBody.attachments.filter { $0.contentType.hasPrefix("image/") }) { attachment in
            await store.inlineImageData(attachment, accountId: accountId)
        }
    }

    private var emailColorScheme: ColorScheme {
        switch appStore.webViewColorScheme {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            return appearance
        }
    }
}

/// Slim bar above a blocked-image email.
private struct ImagesBlockedBar: View {
    var show: () -> Void

    var body: some View {
        HStack {
            Label("Images blocked", systemImage: "photo")
            Spacer()
            Button("Show", action: show)
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

#if os(macOS)
private struct EmailFindBar: View {
    @EnvironmentObject private var controller: WebViewController
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Find in email", text: $controller.findText)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { controller.find() }
                .onChange(of: controller.findText) { controller.find() }
                .onExitCommand { controller.closeFind() }
            if controller.findNotFound {
                Text("Not found").font(.caption).foregroundStyle(.secondary)
            }
            Button { controller.find(forward: false) } label: { Image(systemName: "chevron.up") }
                .help("Previous match")
            Button { controller.find() } label: { Image(systemName: "chevron.down") }
                .help("Next match")
            Button("Done") { controller.closeFind() }
        }
        // One size for the field and every button.
        .controlSize(.large)
        .padding(8)
        .background(.bar)
        // A short delay lets the field exist before it takes focus.
        .onAppear { Task { @MainActor in focused = true } }
        .onChange(of: controller.findFocusRequest) { focused = true }
    }
}
#endif

//#Preview {
//    MessageDetailWebView()
//}
