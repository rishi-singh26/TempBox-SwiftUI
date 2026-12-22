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
    /// Measured height of the banner, which floats over the web view on iOS.
    @State private var bannerHeight: CGFloat = 0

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

    private var showsBanner: Bool {
        appStore.showImagesBlockedBanner
            && messageDetailController.canShowImages(
                for: message, global: appStore.loadRemoteImages, store: addressStore)
    }

    private var banner: some View {
        ImagesBlockedBar {
            messageDetailController.imagesShownForMessageId = message.remoteId
        }
    }

    @ViewBuilder
    private var webView: some View {
        if let page {
            WebView(html: page, documentId: message.remoteId, appearance: emailColorScheme,
                    inlineImages: inlineImages, topInset: showsBanner ? bannerHeight : 0,
                    controller: webViewController)
        } else {
            Color.clear
        }
    }

    var body: some View {
        container
        .onAppear { webViewController.hasDocument = true }
        .onDisappear {
            webViewController.hasDocument = false
            webViewController.setSubjectHidden(false)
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
                                      allowRemoteImages: pageKey.allowImages, layout: Self.layout)
        }
    }

    @ViewBuilder
    private var container: some View {
#if os(iOS)
        // The web view fills the screen, under the bars (as in Mail), and the banner floats over
        // it. The web view pushes its content down by the banner's height, so the toolbars keep
        // content behind them. `.all` also covers the find bar, which would otherwise shrink the
        // web view and leave an opaque strip behind the bottom toolbar.
        ZStack(alignment: .top) {
            webView
                .ignoresSafeArea(.all)
            if showsBanner {
                banner
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bannerHeight = $0 }
            }
        }
#else
        VStack(spacing: 0) {
            if showsBanner { banner }
            if webViewController.isFindVisible {
                EmailFindBar()
            }
            webView
        }
#endif
    }

#if os(iOS)
    private static let layout = EmailHTML.Layout.mobile
#else
    private static let layout = EmailHTML.Layout.desktop
#endif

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
