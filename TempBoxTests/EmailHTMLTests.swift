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
                        subject: String = "Hello", date: String = "Today") -> String {
        EmailHTML.header(senderName: name, senderAddress: address, subject: subject, dateText: date)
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

    func testHeader_followsTheThemeThroughCSS() {
        let html = header()
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(html.contains("shadowrootmode=\"open\""), "Isolated from the email's CSS")
    }

    func testHeader_escapesDate() {
        XCTAssertFalse(header(date: "<b>x</b>").contains("<b>"))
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

    // MARK: - appearance

    func testAppearance_plainHTMLFollowsTheTheme() {
        XCTAssertEqual(EmailHTML.appearance(ofHTML: "<p>Hello <b>there</b></p>"), .plain)
        XCTAssertEqual(EmailHTML.appearance(ofHTML: "<div dir=\"ltr\">hi</div>"), .plain)
    }

    func testAppearance_stylingMakesItStyled() {
        for html in ["<style>p{}</style><p>x", "<p style=\"color:red\">x", "<STYLE>p{}</STYLE>",
                     "<body bgcolor=\"#eee\">x", "<font color=red>x</font>", "<table background=\"a.png\">"] {
            XCTAssertEqual(EmailHTML.appearance(ofHTML: html), .styled, html)
        }
    }

    func testAppearance_darkSupportIsAdaptive() {
        XCTAssertEqual(EmailHTML.appearance(ofHTML: "<style>@media (prefers-color-scheme: dark){p{}}</style>"), .adaptive)
        XCTAssertEqual(EmailHTML.appearance(ofHTML: "<meta name=\"color-scheme\" content=\"light dark\"><p style=\"x\">"), .adaptive)
    }

    func testAppearance_dataAttributesAreNotStyling() {
        XCTAssertEqual(EmailHTML.appearance(ofHTML: "<p data-style=\"x\" data-color=\"y\">hi</p>"), .plain)
    }

    // MARK: - document

    private func document(html: String? = nil, text: String? = nil, images: Bool = false) -> String {
        EmailHTML.document(html: html, text: text, senderName: "Alice", senderAddress: "alice@test.io",
                           subject: "Hello", dateText: "Today", allowRemoteImages: images)
    }

    func testDocument_securityPolicyComesBeforeAnyEmailContent() throws {
        let doc = document(html: "<p id=\"marker\">x</p>")
        let policy = try XCTUnwrap(doc.range(of: "Content-Security-Policy"))
        let marker = try XCTUnwrap(doc.range(of: "marker"))
        XCTAssertLessThan(policy.lowerBound, marker.lowerBound)
        XCTAssertTrue(doc.hasPrefix("<!DOCTYPE html PUBLIC"))
        XCTAssertTrue(document(images: true).contains("img-src https: data:"))
        XCTAssertTrue(document().contains("img-src data: tempbox-attachment:;"))
    }

    func testDocument_plainTextIsEscapedAndWrapped() throws {
        let doc = document(text: "</pre><script>x()</script> a < b")
        XCTAssertFalse(doc.contains("<script>"))
        XCTAssertTrue(doc.contains("&lt;/pre&gt;&lt;script&gt;"))
        XCTAssertEqual(doc.components(separatedBy: "</pre>").count, 2, "Only the closing tag we add")
    }

    func testDocument_prefersHTMLAndFallsBackToText() {
        XCTAssertTrue(document(html: "<p>from html</p>", text: "from text").contains("from html"))
        XCTAssertFalse(document(html: "<p>from html</p>", text: "from text").contains("from text"))
        XCTAssertTrue(document(html: " \n\t ", text: "from text").contains("from text"))
        XCTAssertTrue(document(html: nil, text: "from text").contains("from text"))
    }

    func testDocument_emptyEmailStillShowsTheHeader() {
        for doc in [document(), document(html: "", text: "  ")] {
            XCTAssertTrue(doc.contains("This email has no content."))
            XCTAssertTrue(doc.contains("alice@test.io"))
        }
    }

    func testDocument_everyKindHasTheHeader() {
        for doc in [document(html: "<p>x</p>"), document(html: "<p style=\"a\">x</p>"),
                    document(html: "<BODY>x</BODY>"), document(text: "x")] {
            XCTAssertTrue(doc.contains("<tempbox-header>"))
        }
    }

    func testDocument_onlyPlainEmailsAreColoured() {
        XCTAssertTrue(document(text: "x").contains("color-scheme: light dark"))
        XCTAssertTrue(document(text: "x").contains("html { background: #ffffff"))
        let styled = document(html: "<p style=\"a\">x</p>")
        XCTAssertTrue(styled.contains("color-scheme: light;"))
        XCTAssertFalse(styled.contains("html { background"), "Would override a bgcolor attribute")
        let adaptive = document(html: "<style>@media (prefers-color-scheme: dark){}</style>")
        XCTAssertTrue(adaptive.contains("color-scheme: light dark"))
        XCTAssertFalse(adaptive.contains("html { background"))
    }

    func testHasRemoteImages() {
        XCTAssertTrue(EmailHTML.hasRemoteImages(#"<p>Hi</p><img src="https://x.test/a.png">"#))
        XCTAssertTrue(EmailHTML.hasRemoteImages("<IMG width=1 SRC='HTTPS://x.test/a.png'>"))
        XCTAssertTrue(EmailHTML.hasRemoteImages(#"<img alt="a" srcset="https://x.test/a.png 2x">"#))
        XCTAssertTrue(EmailHTML.hasRemoteImages(#"<td background="https://x.test/bg.png">"#))
        XCTAssertTrue(EmailHTML.hasRemoteImages(#"<div style="background:url('https://x.test/bg.png')">"#))
        XCTAssertFalse(EmailHTML.hasRemoteImages(#"<img src="data:image/png;base64,AAAA">"#))
        XCTAssertFalse(EmailHTML.hasRemoteImages(#"<a href="https://x.test/a.png">link</a>"#))
        XCTAssertFalse(EmailHTML.hasRemoteImages("plain https://x.test/a.png"))
        XCTAssertFalse(EmailHTML.hasRemoteImages(nil))
    }
}
