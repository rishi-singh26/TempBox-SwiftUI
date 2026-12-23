//
//  EmailDocumentRenderingTests.swift
//  TempBoxTests
//
//  The page built by EmailHTML, rendered by a real web view (nothing here reaches the network).
//

import XCTest
import WebKit
@testable import TempBox

@MainActor
final class EmailDocumentRenderingTests: XCTestCase {

    private var webView: WKWebView!
    private var coordinator: TempBox.WebView.Coordinator!
#if os(iOS)
    private var window: UIWindow?
#endif

    override func setUp() async throws {
        try await super.setUp()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 600),
                            configuration: TempBox.WebView.makeConfiguration())
        coordinator = TempBox.WebView.Coordinator()
        coordinator.openExternally = { _ in }
        webView.navigationDelegate = coordinator
#if os(iOS)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window?.addSubview(webView)
        window?.isHidden = false
#endif
    }

    override func tearDown() async throws {
#if os(iOS)
        window?.isHidden = true
        window = nil
#endif
        webView = nil
        coordinator = nil
        try await super.tearDown()
    }

    private func render(html: String? = nil, text: String? = nil,
                        layout: EmailHTML.Layout = .desktop) async throws {
        coordinator.load(EmailHTML.document(html: html, text: text, senderName: "Alice Smith",
                                            senderAddress: "alice@test.io", subject: "Quarterly report",
                                            dateText: "Today", allowRemoteImages: false, layout: layout), in: webView)
        let finished = await waitUntil { !self.webView.isLoading }
        XCTAssertTrue(finished)
        try await Task.sleep(for: .milliseconds(300))
    }

    private func rawJS(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    private func js(_ script: String) async throws -> String {
        "\(try await webView.evaluateJavaScript(script) ?? "nil")"
    }

    private let card = "document.querySelector('tempbox-header').shadowRoot.querySelector('.card')"
    private let subject = "document.querySelector('tempbox-header').shadowRoot.querySelector('.subject')"

    private func assertHeaderShows(_ label: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let text = try await js("\(subject).innerText")
        XCTAssertEqual(text, "Quarterly report", label, file: file, line: line)
        let height = try await js("\(subject).getBoundingClientRect().height")
        XCTAssertGreaterThan(Double(height) ?? 0, 5, "\(label): visible", file: file, line: line)
    }

    func testPageIsNotInFullQuirksMode() async throws {
        try await render(html: "<p>hi</p>")
        let mode = try await js("document.compatMode")
        XCTAssertEqual(mode, "CSS1Compat")
    }

    func testEveryKindOfEmailShowsTheHeader() async throws {
        try await render(text: "plain body")
        try await assertHeaderShows("plain text")
        try await render(html: "<p>fragment</p>")
        try await assertHeaderShows("fragment")
        try await render(html: "<div style=\"color:red\">styled fragment</div>")
        try await assertHeaderShows("styled fragment")
        try await render(html: "<HTML><HEAD><STYLE>p{color:red}</STYLE></HEAD><BODY><P>upper case</P></BODY></HTML>")
        try await assertHeaderShows("upper case document")
        try await render(html: "")
        try await assertHeaderShows("empty email")
        let body = try await js("document.body.innerText")
        XCTAssertTrue(body.contains("This email has no content."))
    }

    func testHostileEmailCSSCannotHideOrMoveTheHeader() async throws {
        try await render(html: """
            <style>
              tempbox-header, .subject, .card { display: none !important; visibility: hidden !important; }
              * { visibility: hidden !important; opacity: 0 !important; position: absolute !important; }
              body { display: flex !important; }
              div { color: transparent !important; }
            </style><p>content</p>
            """)
        try await assertHeaderShows("hostile CSS")
        let host = try await js("getComputedStyle(document.querySelector('tempbox-header')).display")
        XCTAssertEqual(host, "block")
        let visibility = try await js("getComputedStyle(\(subject)).visibility")
        XCTAssertEqual(visibility, "visible")
    }

    func testEmailDocumentIsMergedIntoThePage() async throws {
        try await render(html: """
            <html lang="de"><head><style>p { color: rgb(255, 0, 0); }</style></head>
            <BODY bgcolor="#eeeeee"><p id="p">hello</p></BODY></html>
            """)
        let bodyColor = try await js("document.body.getAttribute('bgcolor')")
        XCTAssertEqual(bodyColor, "#eeeeee")
        let paragraph = try await js("getComputedStyle(document.getElementById('p')).color")
        XCTAssertEqual(paragraph, "rgb(255, 0, 0)")
        let language = try await js("document.documentElement.lang")
        XCTAssertEqual(language, "de")
    }

    func testHeaderLinkIsStillATappableMailto() async throws {
        try await render(text: "x")
        let href = try await js("document.querySelector('tempbox-header').shadowRoot.querySelector('.addr a').getAttribute('href')")
        XCTAssertEqual(href, "mailto:alice@test.io")
    }

    func testHeaderStaysAtTheTopWhileScrolling() async throws {
        try await render(html: "<p>top</p><div style=\"height:3000px\">tall</div><p>end</p>")
        _ = try await js("window.scrollTo(0, 800); 1")
        let top = try await js("document.querySelector('tempbox-header').getBoundingClientRect().top")
        XCTAssertEqual(Double(top) ?? 99, 0, accuracy: 0.5)
        try await assertHeaderShows("while scrolled")
    }

    // MARK: mobile layout

    func testMobileHeaderScrollsAwayWithTheEmail() async throws {
        try await render(html: "<p>top</p><div style=\"height:3000px\">tall</div><p>end</p>", layout: .mobile)
        try await assertHeaderShows("at rest")
        let restTop = Double(try await js("document.querySelector('tempbox-header').getBoundingClientRect().top")) ?? 0
        _ = try await js("window.scrollTo(0, 800); 1")
        let top = try await js("document.querySelector('tempbox-header').getBoundingClientRect().top")
        XCTAssertEqual(Double(top) ?? 0, restTop - 800, accuracy: 0.5)
        let position = try await js("getComputedStyle(document.querySelector('tempbox-header')).position")
        XCTAssertEqual(position, "static")
    }

    func testMobileHeaderShowsForEveryKindOfEmail() async throws {
        for (label, html, text): (String, String?, String?) in [
            ("plain text", nil, "body"), ("fragment", "<p>x</p>", nil),
            ("styled", "<div style=\"color:red\">x</div>", nil), ("empty", "", nil)] {
            try await render(html: html, text: text, layout: .mobile)
            try await assertHeaderShows(label)
        }
    }

    func testMobileHeaderSurvivesHostileEmailCSS() async throws {
        try await render(html: "<style>tempbox-header, .subject { display: none !important; }</style><p>x</p>", layout: .mobile)
        try await assertHeaderShows("hostile CSS")
    }

    // MARK: subject measuring

    func testMeasureScriptReturnsTheHeaderBottom() async throws {
        try await render(html: "<p>x</p>", layout: .mobile)
        let result = try await rawJS(SubjectTitle.measureScript)
        let bottom = try XCTUnwrap(SubjectTitle.bottom(from: result))
        let subjectBottom = try await js("\(subject).getBoundingClientRect().bottom")
        // The header ends just under the subject line.
        XCTAssertGreaterThanOrEqual(Double(bottom), Double(subjectBottom) ?? .infinity)
        XCTAssertLessThan(Double(bottom) - (Double(subjectBottom) ?? 0), 40)
    }

    func testMeasureScriptIsIndependentOfScrollPosition() async throws {
        try await render(html: "<div style=\"height:3000px\">tall</div>", layout: .mobile)
        let before = try await rawJS(SubjectTitle.measureScript)
        _ = try await js("window.scrollTo(0, 900); 1")
        let after = try await rawJS(SubjectTitle.measureScript)
        XCTAssertEqual(try XCTUnwrap(SubjectTitle.bottom(from: before)),
                       try XCTUnwrap(SubjectTitle.bottom(from: after)), accuracy: 0.5)
    }

    func testMeasureScriptReturnsNothingWithoutAHeader() async throws {
        webView.loadHTMLString("<html><body>no header</body></html>", baseURL: nil)
        _ = await waitUntil { !self.webView.isLoading }
        let result = try await rawJS(SubjectTitle.measureScript)
        XCTAssertNil(SubjectTitle.bottom(from: result))
    }

    func testMeasureScriptGrowsWithALongSubject() async throws {
        func bottom(subject: String) async throws -> CGFloat {
            coordinator.load(EmailHTML.document(html: "<p>x</p>", text: nil, senderName: "A", senderAddress: "a@b.c",
                                                subject: subject, dateText: "Today", allowRemoteImages: false,
                                                layout: .mobile), in: webView)
            _ = await waitUntil { !self.webView.isLoading }
            let result = try await rawJS(SubjectTitle.measureScript)
            return try XCTUnwrap(SubjectTitle.bottom(from: result))
        }
        let short = try await bottom(subject: "Hi")
        let long = try await bottom(subject: String(repeating: "Very long subject ", count: 20))
        XCTAssertGreaterThan(long, short + 20)
    }

    func testReloadingTheSameEmailKeepsTheScrollPosition() async throws {
        func page(_ tail: String) -> String {
            EmailHTML.document(html: "<div style=\"height:3000px\">tall</div>\(tail)", text: nil, senderName: "A",
                               senderAddress: "a@b.c", subject: "S", dateText: "Today", allowRemoteImages: false)
        }
        coordinator.load(page("one"), in: webView, documentId: "m1")
        _ = await waitUntil { !self.webView.isLoading }
        _ = try await js("window.scrollTo(0, 700); 1")

        coordinator.load(page("two"), in: webView, documentId: "m1")
        let kept = await waitUntil { (try? await self.js("window.scrollY")) == "700" }
        XCTAssertTrue(kept, "Same email: scroll is restored")

        coordinator.load(page("three"), in: webView, documentId: "m2")
        let reset = await waitUntil { (try? await self.js("window.scrollY")) == "0" }
        XCTAssertTrue(reset, "Another email starts at the top")
    }

    func testProcessCrashReloadsOnlyOnce() async throws {
        try await render(text: "hello")
        coordinator.webViewWebContentProcessDidTerminate(webView)
        XCTAssertTrue(webView.isLoading, "First crash reloads the email")
        _ = await waitUntil { !self.webView.isLoading }
        try await assertHeaderShows("after reload")
        coordinator.webViewWebContentProcessDidTerminate(webView)
        XCTAssertFalse(webView.isLoading, "A second crash does not loop")
    }

    func testPDFIsSplitIntoA4Pages() throws {
        var box = CGRect(x: 0, y: 0, width: 600, height: 2500)
        let data = NSMutableData()
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()

        let paged = try XCTUnwrap(PDFPagination.paginate(data as Data))
        let document = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: paged as CFData))))
        XCTAssertEqual(document.numberOfPages, 3)  // 600 pt wide scales to 523: 2500 pt becomes 2179; 770 pt per page
        let size = try XCTUnwrap(document.page(at: 1)).getBoxRect(.mediaBox).size
        XCTAssertEqual(size, CGSize(width: 595, height: 842))
    }

    func testHeaderIsFlush() async throws {
        try await render(text: "hello")
        let radius = try await js("getComputedStyle(\(card)).borderTopLeftRadius")
        let margin = try await js("getComputedStyle(\(card)).marginTop")
        XCTAssertEqual(radius, "0px")
        XCTAssertEqual(margin, "0px")
    }

    func testWideImagesAreScaledToThePage() async throws {
        try await render(html: "<img id=\"i\" width=\"1200\" height=\"100\" src=\"data:image/gif;base64,R0lGODlhAQABAAAAACw=\">")
        let width = try await js("document.getElementById('i').getBoundingClientRect().width")
        XCTAssertLessThanOrEqual(Double(width) ?? 9999, 400)
    }
}
