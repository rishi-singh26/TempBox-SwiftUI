//
//  EmailNavigationPolicyTests.swift
//  TempBoxTests
//

import XCTest
import WebKit
@testable import TempBox

final class EmailNavigationPolicyTests: XCTestCase {

    private func decide(_ type: WKNavigationType, _ url: String, frame: Bool = true,
                        loading: Bool = false) -> EmailNavigationPolicy.Decision {
        EmailNavigationPolicy.decide(type: type, url: URL(string: url), hasTargetFrame: frame,
                                     isLoadingContent: loading)
    }

    func testOwnLoad_isAllowedOnlyWhileLoading() {
        XCTAssertEqual(decide(.other, "about:blank", loading: true), .allow)
        XCTAssertEqual(decide(.other, "about:blank"), .cancel)
    }

    func testRedirectsByTheEmail_areCancelled() {
        for url in ["https://example.com", "data:text/html,x", "about:blank#x"] {
            XCTAssertEqual(decide(.other, url, loading: true), .cancel, url)
        }
    }

    func testFormsReloadAndHistory_areCancelled() {
        for type in [WKNavigationType.formSubmitted, .formResubmitted, .reload, .backForward] {
            XCTAssertEqual(decide(type, "https://example.com", loading: true), .cancel)
            XCTAssertEqual(decide(type, "https://example.com", frame: false), .cancel)
        }
    }

    func testLinks_openExternallyOnlyForKnownSchemes() {
        for url in ["https://a.com", "HTTP://a.com", "mailto:a@b.co", "tel:123"] {
            XCTAssertEqual(decide(.linkActivated, url), .openExternally, url)
            XCTAssertEqual(decide(.linkActivated, url, frame: false), .openExternally, url)
        }
        for url in ["file:///etc/hosts", "sms:123", "myapp://x", "data:text/html,x", "about:blank", "page.html"] {
            XCTAssertEqual(decide(.linkActivated, url), .cancel, url)
        }
    }

    func testInPageAnchor_isAllowedInTheSameFrame() {
        XCTAssertEqual(decide(.linkActivated, "about:blank#top"), .allow)
        XCTAssertEqual(decide(.linkActivated, "about:blank%23top"), .allow, "The form iOS reports")
        XCTAssertEqual(decide(.linkActivated, "about:blank#top", frame: false), .cancel)
    }
}

/// The policy as wired into a real web view. Nothing here reaches the network.
@MainActor
final class EmailWebViewSecurityTests: XCTestCase {

    private var webView: WKWebView!
    private var coordinator: TempBox.WebView.Coordinator!
    private var opened: [URL] = []
#if os(iOS)
    private var window: UIWindow?
#endif

    override func setUp() async throws {
        try await super.setUp()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300),
                            configuration: TempBox.WebView.makeConfiguration())
        coordinator = TempBox.WebView.Coordinator()
        coordinator.openExternally = { [unowned self] in opened.append($0) }
        webView.navigationDelegate = coordinator
        opened = []
#if os(iOS)
        // Outside a window an iOS web view does not scroll.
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

    private func load(_ body: String, head: String = "") async throws {
        coordinator.load(EmailHTML.contentSecurityPolicy()
                         + "<html><head>\(head)</head><body>\(body)</body></html>", in: webView)
        let finished = await waitUntil { !self.webView.isLoading }
        XCTAssertTrue(finished)
        try await Task.sleep(for: .milliseconds(300))
    }

    private func js(_ script: String) async throws -> String {
        "\(try await webView.evaluateJavaScript(script) ?? "nil")"
    }

    func testDoesNotKeepWebsiteData() {
        XCTAssertFalse(TempBox.WebView.makeConfiguration().websiteDataStore.isPersistent)
    }

    func testMetaRefresh_leavesTheEmailInPlace() async throws {
        try await load("<p>original</p>",
                       head: "<meta http-equiv='refresh' content='0;url=https://example.invalid/r'>")
        let text = try await js("document.body.innerText")
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "original")
        XCTAssertEqual(webView.url?.absoluteString, "about:blank")
        XCTAssertTrue(opened.isEmpty)
    }

    func testFormSubmit_doesNothing() async throws {
        try await load("<form action='https://example.invalid/f' target='_blank'><button id='b'>go</button></form>")
        _ = try await js("document.getElementById('b').click(); 1")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(webView.url?.absoluteString, "about:blank")
        XCTAssertTrue(opened.isEmpty)
    }

    func testLinkTap_isOfferedOutsideTheApp() async throws {
        try await load("<a id='a' href='https://example.invalid/page'>link</a>")
        _ = try await js("document.getElementById('a').click(); 1")
        let asked = await waitUntil { !self.opened.isEmpty }
        XCTAssertTrue(asked)
        XCTAssertEqual(opened.map(\.absoluteString), ["https://example.invalid/page"])
    }

    func testInPageAnchor_scrollsAndKeepsTheContent() async throws {
        try await load("<a id='a' href='#s'>jump</a><div style='height:2000px'></div><p id='s'>section</p><div style='height:2000px'></div>")
        _ = try await js("document.getElementById('a').click(); 1")
        try await Task.sleep(for: .milliseconds(300))
        let hash = try await js("location.hash")
        XCTAssertEqual(hash, "#s", "The jump was allowed")
        let offset = try await js("window.scrollY")
        XCTAssertGreaterThan(Double(offset) ?? 0, 1000)
        let text = try await js("document.getElementById('s').innerText")
        XCTAssertEqual(text, "section")
        XCTAssertTrue(opened.isEmpty)
    }

    /// Reloading with new content (theme, "Show Images") must still be allowed.
    func testSecondLoad_replacesTheContent() async throws {
        try await load("<p>first</p>")
        coordinator.load("<p>superseded</p>", in: webView)
        try await load("<p>second</p>")
        let text = try await js("document.body.innerText")
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "second")
    }
}
