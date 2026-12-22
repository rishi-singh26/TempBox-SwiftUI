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
        Group {
            if let page {
                WebView(html: page, documentId: message.remoteId, appearance: emailColorScheme,
                        controller: webViewController)
            } else {
                Color.clear
            }
        }
        .task(id: pageKey) {
            page = EmailHTML.document(html: emailBody.htmlString, text: emailBody.text,
                                      senderName: message.senderName, senderAddress: message.senderAddress,
                                      subject: message.subject, dateText: message.createdAtFormatted,
                                      allowRemoteImages: pageKey.allowImages)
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

//#Preview {
//    MessageDetailWebView()
//}
