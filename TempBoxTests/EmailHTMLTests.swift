//
//  EmailHTMLTests.swift
//  TempBoxTests
//
//  Email content is untrusted. These guard the escaping and the content policy.
//

import XCTest
@testable import TempBox

final class EmailHTMLTests: XCTestCase {

    private func header(name: String = "Alice", address: String = "alice@test.io",
                        subject: String = "Hello", date: String = "Today", dark: Bool = false) -> String {
        EmailHTML.header(senderName: name, senderAddress: address, subject: subject, dateText: date, isDark: dark)
    }

    // MARK: - header escaping

    func testHeader_escapesSubject() {
        let html = header(subject: "<script>alert(1)</script>")
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
    }

    func testHeader_escapesSenderName() {
        let html = header(name: "\"><img src=x onerror=alert(1)>")
        XCTAssertFalse(html.contains("<img"))
        XCTAssertTrue(html.contains("&lt;img src=x onerror=alert(1)&gt;"))
    }

    func testHeader_senderAddressCannotBreakOutOfHref() {
        let html = header(address: "a\"onmouseover=\"alert(1)@test.io")
        XCTAssertFalse(html.contains("mailto:a\"onmouseover"))
        XCTAssertTrue(html.contains("mailto:a&quot;onmouseover=&quot;alert(1)@test.io"))
    }

    func testHeader_withoutSenderName_showsAddressAndNoMailtoLink() {
        let html = header(name: "", address: "only@test.io")
        XCTAssertTrue(html.contains("only@test.io"))
        XCTAssertFalse(html.contains("mailto:"))
    }

    func testHeader_withSenderName_linksAddress() {
        XCTAssertTrue(header().contains("mailto:alice@test.io"))
    }

    func testHeader_plainTextIsNotAltered() {
        let html = header(name: "Alice Smith", subject: "Invoice #42 (April)")
        XCTAssertTrue(html.contains("Alice Smith"))
        XCTAssertTrue(html.contains("Invoice #42 (April)"))
    }

    func testHeader_includesDate() {
        XCTAssertTrue(header(date: "14th Dec, 10:00").contains("14th Dec, 10:00"))
    }

    func testHeader_usesColorsForAppearance() {
        XCTAssertTrue(header(dark: true).contains("#1a1a1a"))
        XCTAssertFalse(header(dark: true).contains("background: #ffffff"))
        XCTAssertTrue(header(dark: false).contains("#ffffff"))
    }

    // MARK: - Content policy

    func testContentSecurityPolicy_blocksEverythingExceptInlineStylesAndDataImages() {
        let csp = EmailHTML.contentSecurityPolicy()
        XCTAssertTrue(csp.contains("Content-Security-Policy"))
        XCTAssertTrue(csp.contains("default-src 'none'"))
        XCTAssertTrue(csp.contains("img-src data:"))
        XCTAssertTrue(csp.contains("form-action 'none'"), "default-src does not cover forms")
        XCTAssertFalse(csp.contains("http:") || csp.contains("https:") || csp.contains("*"),
                       "No remote origin may be allowed")
        XCTAssertFalse(csp.contains("script-src"))
        XCTAssertFalse(csp.contains("'unsafe-eval'"))
    }

    func testContentSecurityPolicy_defaultBlocksRemoteImages() {
        XCTAssertEqual(EmailHTML.contentSecurityPolicy(), EmailHTML.contentSecurityPolicy(allowRemoteImages: false))
        XCTAssertFalse(EmailHTML.contentSecurityPolicy().contains("img-src https:"))
    }

    func testContentSecurityPolicy_allowingImages_opensOnlyImagesToHTTPS() {
        let csp = EmailHTML.contentSecurityPolicy(allowRemoteImages: true)
        XCTAssertTrue(csp.contains("img-src https: data:"))
        XCTAssertTrue(csp.contains("default-src 'none'"), "Everything else stays blocked")
        XCTAssertFalse(csp.contains("script-src"))
        XCTAssertFalse(csp.contains("http: "), "Plain http is not allowed")
        XCTAssertFalse(csp.contains("*"))
        // Fonts, styles and frames must not gain remote access.
        XCTAssertTrue(csp.contains("font-src data:"))
        XCTAssertTrue(csp.contains("style-src 'unsafe-inline'"))
        XCTAssertFalse(csp.contains("frame-src"))
    }

    func testContentSecurityPolicy_isAValidMetaTagInBothModes() {
        for allow in [false, true] {
            let csp = EmailHTML.contentSecurityPolicy(allowRemoteImages: allow)
            XCTAssertTrue(csp.hasPrefix("<meta http-equiv=\"Content-Security-Policy\" content=\""))
            XCTAssertTrue(csp.hasSuffix("\">"))
            XCTAssertEqual(csp.filter { $0 == "\"" }.count, 4, "Only the attribute quotes")
        }
    }

    // MARK: - displayHTML

    func testDisplayHTML_prefersHTML() {
        XCTAssertEqual(EmailHTML.displayHTML(html: "<p>hi</p>", text: "hi"), "<p>hi</p>")
    }

    func testDisplayHTML_emptyHTML_fallsBackToEscapedText() throws {
        let result = try XCTUnwrap(EmailHTML.displayHTML(html: "", text: "a < b & c"))
        XCTAssertTrue(result.hasPrefix("<pre"))
        XCTAssertTrue(result.contains("a &lt; b &amp; c"))
        XCTAssertFalse(result.contains("a < b"))
    }

    func testDisplayHTML_whitespaceOnlyHTML_fallsBackToText() throws {
        let result = try XCTUnwrap(EmailHTML.displayHTML(html: " \n\t ", text: "plain body"))
        XCTAssertTrue(result.contains("plain body"))
    }

    func testDisplayHTML_nilHTML_usesText() throws {
        let result = try XCTUnwrap(EmailHTML.displayHTML(html: nil, text: "plain body"))
        XCTAssertTrue(result.contains("plain body"))
    }

    func testDisplayHTML_textCannotInjectMarkup() throws {
        let result = try XCTUnwrap(EmailHTML.displayHTML(html: nil, text: "</pre><script>x()</script>"))
        XCTAssertFalse(result.contains("<script>"))
        XCTAssertEqual(result.components(separatedBy: "</pre>").count, 2, "Only the closing tag we add")
    }

    func testDisplayHTML_nothingToShow() {
        XCTAssertNil(EmailHTML.displayHTML(html: nil, text: nil))
        XCTAssertNil(EmailHTML.displayHTML(html: nil, text: "  "))
        XCTAssertEqual(EmailHTML.displayHTML(html: "", text: nil), "")
    }
}
