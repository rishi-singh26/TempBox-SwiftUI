//
//  InlineImageTests.swift
//  TempBoxTests
//
//  Pictures that belong to the email (mail.tm writes `attachment:<id>` for `cid:`).
//

import XCTest
import WebKit
@testable import TempBox

final class InlineImageRewriteTests: XCTestCase {

    func testRewrite_turnsAttachmentSourcesIntoTheAppScheme() {
        let html = #"<img src="attachment:ATTACH000001" alt="a" width="5">"#
        XCTAssertEqual(EmailHTML.rewriteInlineImages(html),
                       #"<img src="tempbox-attachment://inline/ATTACH000001" alt="a" width="5">"#)
    }

    func testRewrite_handlesQuotesAndCase() {
        XCTAssertTrue(EmailHTML.rewriteInlineImages("<IMG SRC='attachment:ATTACH000002'>")
            .contains("tempbox-attachment://inline/ATTACH000002"))
        XCTAssertTrue(EmailHTML.rewriteInlineImages("<img src=attachment:ATTACH000003>")
            .contains("tempbox-attachment://inline/ATTACH000003"))
    }

    func testRewrite_leavesOtherSourcesAlone() {
        for html in [#"<img src="https://a.test/x.png">"#, #"<img src="data:image/png;base64,AAAA">"#,
                     #"<a href="attachment:ATTACH000001">file</a>"#, #"<p>src is attachment:ATTACH000001</p>"#] {
            XCTAssertEqual(EmailHTML.rewriteInlineImages(html), html)
        }
    }

    func testPolicy_allowsTheAppSchemeWithoutOpeningAnythingElse() {
        let csp = EmailHTML.contentSecurityPolicy()
        XCTAssertTrue(csp.contains("img-src data: tempbox-attachment:"))
        XCTAssertFalse(csp.contains("https:"))
        XCTAssertTrue(EmailHTML.contentSecurityPolicy(allowRemoteImages: true)
            .contains("img-src https: data: tempbox-attachment:"))
    }

    func testOnlyRasterPicturesAreServed() {
        for type in ["image/jpeg", "image/PNG", "image/gif; name=x", "image/webp", "image/heic"] {
            XCTAssertTrue(InlineImageSchemeHandler.isAllowed(contentType: type), type)
        }
        for type in ["image/svg+xml", "text/html", "application/pdf", "", "image/"] {
            XCTAssertFalse(InlineImageSchemeHandler.isAllowed(contentType: type), type)
        }
    }

    func testAttachmentId_onlyForTheAppScheme() {
        XCTAssertEqual(InlineImageSchemeHandler.attachmentId(
            from: URL(string: "tempbox-attachment://inline/ATTACH000001")!), "ATTACH000001")
        XCTAssertNil(InlineImageSchemeHandler.attachmentId(from: URL(string: "https://inline/ATTACH000001")!))
        XCTAssertNil(InlineImageSchemeHandler.attachmentId(from: URL(string: "tempbox-attachment://inline/")!))
    }
}

/// The handler inside a real web view. Nothing reaches the network.
@MainActor
final class InlineImageRenderingTests: XCTestCase {
    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    private var webView: WKWebView!
    private var handler: InlineImageSchemeHandler!
    private var coordinator: TempBox.WebView.Coordinator!
    private var loads: [String] = []
#if os(iOS)
    private var window: UIWindow?
#endif

    override func setUp() async throws {
        try await super.setUp()
        let config = TempBox.WebView.makeConfiguration()
        handler = InlineImageSchemeHandler()
        config.setURLSchemeHandler(handler, forURLScheme: InlineImageSchemeHandler.scheme)
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 600), configuration: config)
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
        handler = nil
        coordinator = nil
        try await super.tearDown()
    }

    private func attachment(_ id: String, type: String) -> AttachmentInfo {
        AttachmentInfo(id: id, filename: "x", contentType: type, size: 1, downloadPath: "/\(id)")
    }

    private func show(_ imgs: String, attachments: [AttachmentInfo]) async throws {
        handler.source = InlineImageSource(attachments: attachments) { [unowned self] item in
            loads.append(item.id)
            return Self.png
        }
        coordinator.load(EmailHTML.document(html: imgs, text: nil, senderName: "A", senderAddress: "a@b.io",
                                            subject: "S", dateText: "now", allowRemoteImages: false), in: webView)
        let finished = await waitUntil { !self.webView.isLoading }
        XCTAssertTrue(finished)
        try await Task.sleep(for: .milliseconds(500))
    }

    private func width(of index: Int) async throws -> Int {
        let value = try await webView.evaluateJavaScript("document.images[\(index)].naturalWidth")
        return (value as? Int) ?? -1
    }

    func testAttachedPictureLoads() async throws {
        try await show(#"<img src="attachment:ATTACH000001">"#,
                       attachments: [attachment("ATTACH000001", type: "image/png")])
        let w = try await width(of: 0)
        XCTAssertEqual(w, 1)
        XCTAssertEqual(loads, ["ATTACH000001"])
    }

    func testUnknownAttachmentAndSvgAreRefused() async throws {
        try await show(#"<img src="attachment:ATTACH000009"><img src="attachment:ATTACH000002">"#,
                       attachments: [attachment("ATTACH000002", type: "image/svg+xml")])
        let missing = try await width(of: 0)
        let svg = try await width(of: 1)
        XCTAssertEqual(missing, 0)
        XCTAssertEqual(svg, 0)
        XCTAssertTrue(loads.isEmpty, "Nothing is downloaded for them")
    }

    func testRemoteImagesStayBlocked() async throws {
        try await show(#"<img src="https://example.invalid/x.png">"#, attachments: [])
        let w = try await width(of: 0)
        XCTAssertEqual(w, 0)
    }
}
