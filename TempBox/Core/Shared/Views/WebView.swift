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

/// Shows the email subject in the navigation title once the header's subject line is scrolled away.
enum SubjectTitle {
    /// Where the header ends, in CSS pixels from the top of the page. The page has no scripts of
    /// its own; this runs from the app. `null` when there is no header.
    static let measureScript = """
    (function() {
      var host = document.querySelector('tempbox-header');
      if (!host) { return null; }
      return host.getBoundingClientRect().bottom + window.scrollY;
    })()
    """

    /// The measured value, or nil when it can't be trusted (no header, hidden header, not a number).
    static func bottom(from result: Any?) -> CGFloat? {
        guard let number = result as? NSNumber else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value > 0 else { return nil }
        return CGFloat(value)
    }

    /// The page has moved under the bars at all (more than a point), so they should show a background.
    static func isScrolled(offsetY: CGFloat, topInset: CGFloat) -> Bool {
        offsetY + topInset > 1
    }

    /// Hidden once the page edge under the bars has reached the bottom of the header.
    /// - Parameters:
    ///   - offsetY: `contentOffset.y`
    ///   - topInset: `adjustedContentInset.top`: what the bars (and banner) cover
    ///   - zoomScale: converts points to CSS pixels (below 1 when a wide email is shrunk to fit)
    static func isHidden(offsetY: CGFloat, topInset: CGFloat, zoomScale: CGFloat, subjectBottom: CGFloat) -> Bool {
        (offsetY + topInset) / max(zoomScale, 0.01) >= subjectBottom
    }
}

struct WebView: PlatformViewRepresentable {
    let html: String
    /// Identifies the email shown. Reloading the same one keeps the scroll position.
    var documentId: String?
    let appearance: ColorScheme
    /// Pictures that belong to the email, if it has any.
    var inlineImages: InlineImageSource?
    /// iOS: extra space above the content, for a bar floating over the web view.
    var topInset: CGFloat = 0
    @ObservedObject var controller: WebViewController

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.controller = controller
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
        applyTopInset(to: webView.scrollView, context: context)
        webView.isOpaque = false
        webView.backgroundColor = .clear
#endif
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
#if os(iOS)
        context.coordinator.observeScrolling(of: webView)
#endif
        context.coordinator.load(html, in: webView, documentId: documentId)
        return webView
    }

    func updateView(_ webView: PlatformWebView, context: Context) {
        // Apply appearance settings on update
        applyAppearance(to: webView)
        context.coordinator.imageHandler?.source = inlineImages
#if os(iOS)
        applyTopInset(to: webView.scrollView, context: context)
#endif
        // Reloading on every SwiftUI update flickers and resets the scroll position.
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.load(html, in: webView, documentId: documentId)
    }
    
#if os(iOS)
    private func applyTopInset(to scrollView: UIScrollView, context: Context) {
        // Only our own share is changed; the web view manages the rest of the insets itself.
        let delta = topInset - context.coordinator.appliedTopInset
        guard delta != 0 else { return }
        context.coordinator.appliedTopInset = topInset
        // Content at the top stays at the top, now below the bar.
        let wasAtTop = scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 1
        scrollView.contentInset.top += delta
        scrollView.verticalScrollIndicatorInsets.top += delta
        if wasAtTop { scrollView.contentOffset.y -= delta }
    }
#endif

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
        weak var controller: WebViewController?
        var loadedHTML: String?
        /// iOS: the part of the top inset that `WebView.topInset` added.
        var appliedTopInset: CGFloat = 0
        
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
#if os(iOS)
                resetSubjectTracking()
#endif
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
#if os(iOS)
            if navigation === contentNavigation { measureSubject() }
#endif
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
        
#if os(iOS)
        // MARK: Subject in the title

        private var scrollObservation: NSKeyValueObservation?
        /// Where the header ends in the page (CSS pixels from the top), once measured.
        private var subjectBottom: CGFloat?
        private var measuredWidth: CGFloat = 0
        /// A measurement of an earlier page must not apply to a newer one.
        private var measureGeneration = 0

        func observeScrolling(of webView: WKWebView) {
            scrollObservation = webView.scrollView.observe(\.contentOffset) { [weak self] _, _ in
                self?.scrollChanged()
            }
        }

        func resetSubjectTracking() {
            measureGeneration += 1
            subjectBottom = nil
            measuredWidth = 0
            controller?.resetScrollState()
        }

        private func scrollChanged() {
            // The header wraps differently at another width, so measure again.
            if let webView, webView.bounds.width != measuredWidth, subjectBottom != nil {
                measureSubject()
            }
            updateSubjectVisibility()
        }

        /// App scripts run even with email JavaScript off.
        private func measureSubject() {
            guard let webView else { return }
            measuredWidth = webView.bounds.width
            measureGeneration += 1
            let generation = measureGeneration
            webView.evaluateJavaScript(SubjectTitle.measureScript) { [weak self] result, _ in
                guard let self, generation == self.measureGeneration else { return }
                self.subjectBottom = SubjectTitle.bottom(from: result)
                self.updateSubjectVisibility()
            }
        }

        private func updateSubjectVisibility() {
            guard let webView else { return }
            let scrollView = webView.scrollView
            controller?.setScrolled(SubjectTitle.isScrolled(
                offsetY: scrollView.contentOffset.y, topInset: scrollView.adjustedContentInset.top))
            guard let subjectBottom else { return }
            controller?.setSubjectHidden(SubjectTitle.isHidden(
                offsetY: scrollView.contentOffset.y, topInset: scrollView.adjustedContentInset.top,
                zoomScale: scrollView.zoomScale, subjectBottom: subjectBottom))
        }
#endif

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
    /// iOS: the subject line has scrolled under the navigation bar, so the title shows it.
    @Published private(set) var isSubjectHidden = false
    /// iOS: the page has started to scroll under the bars, so the top bar shows its background.
    @Published private(set) var isScrolled = false

    private var subjectHiddenTarget = false
    private var scrolledTarget = false
    private var updateScheduled = false

    func setSubjectHidden(_ hidden: Bool) {
        subjectHiddenTarget = hidden
        scheduleUpdate()
    }

    func setScrolled(_ scrolled: Bool) {
        scrolledTarget = scrolled
        scheduleUpdate()
    }

    /// A new page starts at the top.
    func resetScrollState() {
        subjectHiddenTarget = false
        scrolledTarget = false
        scheduleUpdate()
    }

    /// Called while scrolling and while views are being updated, where publishing straight away
    /// is not allowed. The latest values win and only a change is published, so scrolling does
    /// not redraw views.
    private func scheduleUpdate() {
        guard !updateScheduled,
              subjectHiddenTarget != isSubjectHidden || scrolledTarget != isScrolled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            if self.isSubjectHidden != self.subjectHiddenTarget { self.isSubjectHidden = self.subjectHiddenTarget }
            if self.isScrolled != self.scrolledTarget { self.isScrolled = self.scrolledTarget }
        }
    }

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
