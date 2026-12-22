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
    var html: String?
    var text: String?
    
    var body: some View {
        WebView(html: processedHTML, appearance: emailColorScheme, controller: webViewController)
    }
    
    private var processedHTML: String {
        let allowImages = messageDetailController.showsRemoteImages(
            for: message, global: appStore.loadRemoteImages, store: addressStore)
        return EmailHTML.document(html: html, text: text, senderName: message.senderName,
                                  senderAddress: message.senderAddress, subject: message.subject,
                                  dateText: message.createdAtFormatted, allowRemoteImages: allowImages)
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
