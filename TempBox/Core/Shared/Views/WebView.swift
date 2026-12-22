//
//  WebView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI
import WebKit
import PDFKit

#if os(iOS)
typealias PlatformViewRepresentable = UIViewRepresentable
typealias PlatformWebView = WKWebView
#elseif os(macOS)
typealias PlatformViewRepresentable = NSViewRepresentable
typealias PlatformWebView = WKWebView
#endif

// Custom error types for better error handling
enum PDFError: LocalizedError {
    case webViewNotAvailable
    case generationFailed(String)
    case contentNotReady
    
    var errorDescription: String? {
        switch self {
        case .webViewNotAvailable:
            return "WebView is not available for PDF generation"
        case .generationFailed(let reason):
            return "PDF generation failed: \(reason)"
        case .contentNotReady:
            return "WebView content is not ready for PDF generation"
        }
    }
}

struct WebView: PlatformViewRepresentable {
    let html: String
    /// Identifies the email shown. Reloading the same one keeps the scroll position.
    var documentId: String?
    let appearance: ColorScheme
    /// Pictures that belong to the email, if it has any.
    var inlineImages: InlineImageSource?
    @ObservedObject var controller: WebViewController

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        controller.coordinator = coordinator
        return coordinator
    }

    /// Email content is untrusted: no scripts, and nothing it loads is kept after the view goes away.
    static func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        // This does not affect evaluateJavaScript calls made by the app.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // No cookies or cache shared between emails, which senders could use to link opens.
        config.websiteDataStore = .nonPersistent()
        return config
    }

    /// Removes what earlier versions saved in the persistent store. Runs once per launch.
    private static let removeStoredWebsiteData: Void = {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {}
    }()

    func makeView(context: Context) -> PlatformWebView {
        _ = Self.removeStoredWebsiteData
        let config = Self.makeConfiguration()
        let imageHandler = InlineImageSchemeHandler()
        imageHandler.source = inlineImages
        config.setURLSchemeHandler(imageHandler, forURLScheme: InlineImageSchemeHandler.scheme)
        context.coordinator.imageHandler = imageHandler
        let webView = WKWebView(frame: .zero, configuration: config)
        // A preview would load the link without asking.
        webView.allowsLinkPreview = false
#if os(iOS)
        webView.isFindInteractionEnabled = true
#elseif os(macOS)
        webView.allowsMagnification = true
#endif
        
        // Apply appearance settings
        applyAppearance(to: webView)
        
#if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .clear
#endif
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.load(html, in: webView, documentId: documentId)
        return webView
    }

    func updateView(_ webView: PlatformWebView, context: Context) {
        // Apply appearance settings on update
        applyAppearance(to: webView)
        context.coordinator.imageHandler?.source = inlineImages
        // Reloading on every SwiftUI update flickers and resets the scroll position.
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.load(html, in: webView, documentId: documentId)
    }
    
    private func applyAppearance(to webView: WKWebView) {
        #if os(iOS)
        switch appearance {
        case .light:
            webView.overrideUserInterfaceStyle = .light
        case .dark:
            webView.overrideUserInterfaceStyle = .dark
        @unknown default:
            webView.overrideUserInterfaceStyle = UITraitCollection.current.userInterfaceStyle
        }
        #elseif os(macOS)
        switch appearance {
        case .light:
            webView.appearance = NSAppearance(named: .aqua)
        case .dark:
            webView.appearance = NSAppearance(named: .darkAqua)
        @unknown default:
            webView.appearance = NSApp.effectiveAppearance
        }
        #endif
    }

    #if os(iOS)
    func makeUIView(context: Context) -> PlatformWebView {
        makeView(context: context)
    }

    func updateUIView(_ uiView: PlatformWebView, context: Context) {
        updateView(uiView, context: context)
    }
    #elseif os(macOS)
    func makeNSView(context: Context) -> PlatformWebView {
        makeView(context: context)
    }

    func updateNSView(_ nsView: PlatformWebView, context: Context) {
        updateView(nsView, context: context)
    }
    #endif

    class Coordinator: NSObject, WKNavigationDelegate {
        /// The web view keeps its scheme handlers only weakly, so the coordinator holds this one.
        var imageHandler: InlineImageSchemeHandler?
        weak var webView: WKWebView?
        var loadedHTML: String?
        
        /// Set while the app's own content is loading.
        private var contentNavigation: WKNavigation?
        /// Replaced by tests, so they never show an alert.
        var openExternally: ((URL) -> Void)?

        private var documentId: String?
        private var reloadedAfterCrash = false
        /// Where to scroll once a reload of the same email has loaded.
        private var pendingScroll: Double?

        func load(_ html: String, in webView: WKWebView, documentId: String? = nil) {
            let isReload = documentId != nil && documentId == self.documentId && loadedHTML != nil
            self.documentId = documentId
            loadedHTML = html
            guard isReload else {
                pendingScroll = nil
                reloadedAfterCrash = false
                contentNavigation = webView.loadHTMLString(html, baseURL: nil)
                return
            }
            // App scripts still run with email JavaScript off.
            webView.evaluateJavaScript("window.scrollY") { [weak self, weak webView] result, _ in
                guard let self, let webView, self.loadedHTML == html else { return }
                self.pendingScroll = result as? Double
                self.contentNavigation = webView.loadHTMLString(html, baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            switch EmailNavigationPolicy.decide(type: navigationAction.navigationType, url: url,
                                                hasTargetFrame: navigationAction.targetFrame != nil,
                                                isLoadingContent: contentNavigation != nil) {
            case .allow:
                decisionHandler(.allow)
            case .cancel:
                decisionHandler(.cancel)
            case .openExternally:
                decisionHandler(.cancel)
                guard let url else { return }
                if let openExternally {
                    openExternally(url)
                } else {
                    confirmAndOpenExternally(url: url)
                }
            }
        }

        /// The web content process was killed (often for memory). Show the email again, once.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard !reloadedAfterCrash, let html = loadedHTML else { return }
            reloadedAfterCrash = true
            pendingScroll = nil
            contentNavigation = webView.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if navigation === contentNavigation, let y = pendingScroll {
                pendingScroll = nil
                webView.evaluateJavaScript("window.scrollTo(0, \(y))")
            }
            contentLoadEnded(navigation)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            contentLoadEnded(navigation)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            contentLoadEnded(navigation)
        }

        /// A superseded load ends too, and must not close the window of the newer one.
        private func contentLoadEnded(_ navigation: WKNavigation?) {
            if navigation === contentNavigation { contentNavigation = nil }
        }
        
        private func confirmAndOpenExternally(url: URL) {
#if os(iOS)
            // Present from the window that holds this email, which may not be the key window.
            guard var presenter = webView?.window?.rootViewController else { return }
            while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
            
            let alert = UIAlertController(title: "Open Link?",
                                          message: "Do you want to open this link in your browser?\n\n\(url.absoluteString)",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Copy", style: .default) { _ in
                url.absoluteString.copyToClipboard()
            })
            alert.addAction(UIAlertAction(title: "Open", style: .default) { _ in
                UIApplication.shared.open(url)
            })
            
            DispatchQueue.main.async {
                presenter.present(alert, animated: true)
            }
            
#elseif os(macOS)
            let alert = NSAlert()
            alert.messageText = "Open Link?"
            alert.informativeText = "Do you want to open this link in your browser?\n\n\(url.absoluteString)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Copy")
            alert.addButton(withTitle: "Cancel")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(url)
            }
            if response == .alertSecondButtonReturn {
                url.absoluteString.copyToClipboard()
            }
#endif
        }
        
        @MainActor
        fileprivate func saveAsPDF() async throws -> Data? {
            guard let webView = webView else {
                throw PDFError.webViewNotAvailable
            }
            // The page must be fully loaded, or the PDF would be blank or partial.
            var waited = 0
            while webView.isLoading || contentNavigation != nil {
                if waited >= 50 { throw PDFError.contentNotReady }
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
#if os(iOS)
            return await withCheckedContinuation { continuation in
                generatePDFiOS(webView: webView) { continuation.resume(returning: $0) }
            }
#elseif os(macOS)
            // createPDF makes one tall page: cut it into A4 pages.
            let tall = try await webView.pdf(configuration: WKPDFConfiguration())
            guard let paged = PDFPagination.paginate(tall) else {
                throw PDFError.generationFailed("The page could not be split into pages")
            }
            return paged
#endif
        }

#if os(iOS)
        private func generatePDFiOS(webView: WKWebView, completion: @escaping (Data?) -> Void) {
            // Use UIPrintPageRenderer with PDFKit
            let renderer = UIPrintPageRenderer()
            let formatter = webView.viewPrintFormatter()
            
            renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
            
            let pageSize = PDFPagination.paper
            let pageMargins = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36) // 0.5" margins
            
            let paperRect = CGRect(origin: .zero, size: pageSize)
            let printableRect = CGRect(
                x: pageMargins.left,
                y: pageMargins.top,
                width: pageSize.width - pageMargins.left - pageMargins.right,
                height: pageSize.height - pageMargins.top - pageMargins.bottom
            )
            
            renderer.setValue(paperRect, forKey: "paperRect")
            renderer.setValue(printableRect, forKey: "printableRect")
            
            // Create PDF data using PDFKit
            let pdfData = NSMutableData()
            UIGraphicsBeginPDFContextToData(pdfData, paperRect, nil)
            
            let numberOfPages = renderer.numberOfPages
            for pageIndex in 0..<numberOfPages {
                UIGraphicsBeginPDFPage()
                let bounds = UIGraphicsGetPDFContextBounds()
                renderer.drawPage(at: pageIndex, in: bounds)
            }
            
            UIGraphicsEndPDFContext()
            
            // Convert to PDFDocument for better handling (optional)
            if let pdfDocument = PDFDocument(data: pdfData as Data) {
                completion(pdfDocument.dataRepresentation())
            } else {
                completion(pdfData as Data)
            }
        }
#endif
        
    }
}

/// Cuts one tall PDF page into A4 pages with 0.5" margins, scaled to fit the width.
enum PDFPagination {
    /// A4 in points (72 per inch).
    static let paper = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 36

    static func paginate(_ data: Data) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }

        let printable = CGSize(width: paper.width - 2 * margin, height: paper.height - 2 * margin)
        let scale = printable.width / box.width
        let sliceHeight = printable.height / scale
        let pageCount = max(1, Int((box.height / sliceHeight - 0.001).rounded(.up)))

        let output = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        for index in 0..<pageCount {
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: margin, y: margin)
            context.clip(to: CGRect(origin: .zero, size: printable))
            context.scaleBy(x: scale, y: scale)
            // PDF origin is bottom-left: page 0 is the top slice.
            context.translateBy(x: -box.minX, y: -(box.minY + box.height - CGFloat(index + 1) * sliceHeight))
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return output as Data
    }
}

final class WebViewController: ObservableObject {
    fileprivate weak var coordinator: WebView.Coordinator?

    /// An email is open in this window.
    @Published var hasDocument = false
    // Find bar, used on macOS. iOS uses the system find navigator.
    @Published var isFindVisible = false
    @Published var findText = ""
    @Published var findNotFound = false
    /// Bumped each time Find is asked for, so the field takes focus even when the bar is already open.
    @Published var findFocusRequest = 0

    @MainActor
    func saveAsPDF() async throws -> Data? {
        try await coordinator?.saveAsPDF()
    }

    // MARK: Find

    @MainActor
    func showFind() {
#if os(iOS)
        coordinator?.webView?.findInteraction?.presentFindNavigator(showingReplace: false)
#else
        isFindVisible = true
        findFocusRequest += 1
#endif
    }

    @MainActor
    func find(forward: Bool = true) {
        guard let webView = coordinator?.webView, !findText.isEmpty else {
            findNotFound = false
            clearFindHighlight()
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = !forward
        configuration.wraps = true
        configuration.caseSensitive = false
        webView.find(findText, configuration: configuration) { [weak self] result in
            self?.findNotFound = !result.matchFound
        }
    }

    @MainActor
    func closeFind() {
        isFindVisible = false
        findText = ""
        findNotFound = false
        clearFindHighlight()
    }

    @MainActor
    private func clearFindHighlight() {
        coordinator?.webView?.evaluateJavaScript("window.getSelection().removeAllRanges()")
    }

#if os(macOS)
    // MARK: Zoom

    @MainActor
    func zoom(by step: CGFloat) {
        guard let webView = coordinator?.webView else { return }
        webView.pageZoom = min(3, max(0.5, webView.pageZoom + step))
    }

    @MainActor
    func resetZoom() {
        coordinator?.webView?.pageZoom = 1
    }
#endif
}

#Preview {
    VStack {
        WebView(html: """
            <html><body>
            <h1>Email Preview (Light)</h1>
            <p>Click <a href='https://www.apple.com'>here</a> to visit Apple.</p>
            </body></html>
        """, appearance: .light, controller: WebViewController())

        WebView(html: """
            <html><body style="background-color: #1a1a1a; color: white;">
            <h1>Email Preview (Dark)</h1>
            <p>Click <a href='https://www.apple.com'>here</a> to visit Apple.</p>
            </body></html>
        """, appearance: .dark, controller: WebViewController())
    }
}
