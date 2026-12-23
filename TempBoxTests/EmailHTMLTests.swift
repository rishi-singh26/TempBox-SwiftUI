//
//  EmailHTMLTests.swift
//  TempBoxTests
//
//  Email content is untrusted. These guard the escaping and the content policy.
//

import XCTest
import Combine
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

    func testHeader_desktopIsSticky() {
        XCTAssertTrue(EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d").contains("sticky"))
    }

    func testHeader_mobileIsNotSticky() {
        let html = EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d", layout: .mobile)
        XCTAssertFalse(html.contains("sticky"))
    }

    func testHeader_mobileStillEscapes() {
        let html = EmailHTML.header(senderName: "<b>n</b>", senderAddress: "a@b.c", subject: "<i>s</i>",
                                    dateText: "<u>d</u>", layout: .mobile)
        XCTAssertFalse(html.contains("<b>n"))
        XCTAssertFalse(html.contains("<i>s"))
        XCTAssertFalse(html.contains("<u>d"))
    }

    func testHeader_mobileStyledStaysLightInDarkMode() {
        let styled = EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d",
                                      layout: .mobile, appearance: .styled)
        let plain = EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d",
                                     layout: .mobile, appearance: .plain)
        XCTAssertFalse(styled.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(plain.contains("prefers-color-scheme: dark"))
    }

    func testDocument_mobileLayoutHasNoStickyHeader() {
        let doc = EmailHTML.document(html: "<p>x</p>", text: nil, senderName: "A", senderAddress: "a@b.c",
                                     subject: "s", dateText: "d", allowRemoteImages: false, layout: .mobile)
        XCTAssertFalse(doc.contains("sticky"))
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

    // MARK: - layout

    func testHeader_desktopKeepsItsGrayCard() {
        let html = header()
        XCTAssertTrue(html.contains("#f5f5f7"))
        XCTAssertTrue(html.contains("position: sticky"))
    }

    func testHeader_mobileIsFlatWithItsOwnBackground() {
        let html = EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d", layout: .mobile)
        XCTAssertFalse(html.contains("#f5f5f7"))
        XCTAssertTrue(html.contains("position: static"))
        XCTAssertTrue(html.contains("background: #ffffff"))
    }

    func testHeader_mobileAdaptiveAndPlainFollowTheTheme() {
        for look in [EmailHTML.Appearance.plain, .adaptive] {
            let html = EmailHTML.header(senderName: "A", senderAddress: "a@b.c", subject: "s", dateText: "d",
                                        layout: .mobile, appearance: look)
            XCTAssertTrue(html.contains("#1a1a1a"), "\(look)")
        }
    }

    func testHeader_mobileKeepsMailtoAndInitials() {
        let html = EmailHTML.header(senderName: "Alice Smith", senderAddress: "alice@test.io", subject: "s",
                                    dateText: "d", layout: .mobile)
        XCTAssertTrue(html.contains("mailto:alice@test.io"))
        XCTAssertTrue(html.contains("AS"))
    }

    func testHeader_mobileWithoutSenderNameShowsAddressOnly() {
        let html = EmailHTML.header(senderName: "", senderAddress: "only@test.io", subject: "s", dateText: "d",
                                    layout: .mobile)
        XCTAssertFalse(html.contains("mailto:"))
        XCTAssertTrue(html.contains("only@test.io"))
    }

    func testDocument_layoutDefaultsToDesktop() {
        let doc = EmailHTML.document(html: "<p>x</p>", text: nil, senderName: "A", senderAddress: "a@b.c",
                                     subject: "s", dateText: "d", allowRemoteImages: false)
        XCTAssertTrue(doc.contains("sticky"))
    }

    func testDocument_mobileStyledEmailGetsALightHeaderOnly() {
        let doc = EmailHTML.document(html: "<div style=\"color:red\">x</div>", text: nil, senderName: "A",
                                     senderAddress: "a@b.c", subject: "s", dateText: "d",
                                     allowRemoteImages: false, layout: .mobile)
        // The page forces light, so the header can't switch to white-on-dark.
        XCTAssertFalse(doc.contains("#1a1a1a"))
    }

    func testDocument_mobilePlainTextKeepsDarkHeader() {
        let doc = EmailHTML.document(html: nil, text: "hello", senderName: "A", senderAddress: "a@b.c",
                                     subject: "s", dateText: "d", allowRemoteImages: false, layout: .mobile)
        XCTAssertTrue(doc.contains("#1a1a1a"))
    }
}

// MARK: - Subject in the title

final class SubjectTitleTests: XCTestCase {

    func testBottom_acceptsNumbers() {
        XCTAssertEqual(SubjectTitle.bottom(from: NSNumber(value: 123.5)), 123.5)
        XCTAssertEqual(SubjectTitle.bottom(from: 90 as Int), 90)
    }

    func testBottom_rejectsMissingOrUnusableValues() {
        XCTAssertNil(SubjectTitle.bottom(from: nil))
        XCTAssertNil(SubjectTitle.bottom(from: NSNull()))
        XCTAssertNil(SubjectTitle.bottom(from: "120"))
        XCTAssertNil(SubjectTitle.bottom(from: 0))
        XCTAssertNil(SubjectTitle.bottom(from: -5))
        XCTAssertNil(SubjectTitle.bottom(from: Double.nan))
        XCTAssertNil(SubjectTitle.bottom(from: Double.infinity))
    }

    func testIsHidden_atRestIsVisible() {
        // At rest the offset is minus the inset: the page top sits just under the bars.
        XCTAssertFalse(SubjectTitle.isHidden(offsetY: -100, topInset: 100, zoomScale: 1, subjectBottom: 120))
    }

    func testIsHidden_switchesAtTheHeaderBottom() {
        XCTAssertFalse(SubjectTitle.isHidden(offsetY: 19, topInset: 100, zoomScale: 1, subjectBottom: 120))
        XCTAssertTrue(SubjectTitle.isHidden(offsetY: 20, topInset: 100, zoomScale: 1, subjectBottom: 120))
        XCTAssertTrue(SubjectTitle.isHidden(offsetY: 2000, topInset: 100, zoomScale: 1, subjectBottom: 120))
    }

    func testIsHidden_bannerInsetCountsAsCovered() {
        // A 30 pt banner under the bar hides the subject 30 pt sooner.
        XCTAssertTrue(SubjectTitle.isHidden(offsetY: -10, topInset: 130, zoomScale: 1, subjectBottom: 120))
    }

    func testIsHidden_zoomedOutPageScalesToCSSPixels() {
        // Shrunk to half size: 60 pt scrolled is 120 CSS px.
        XCTAssertTrue(SubjectTitle.isHidden(offsetY: 60, topInset: 0, zoomScale: 0.5, subjectBottom: 120))
        XCTAssertFalse(SubjectTitle.isHidden(offsetY: 59, topInset: 0, zoomScale: 0.5, subjectBottom: 120))
    }

    func testIsHidden_bounceAtTheTopIsVisible() {
        XCTAssertFalse(SubjectTitle.isHidden(offsetY: -300, topInset: 100, zoomScale: 1, subjectBottom: 120))
    }

    func testIsScrolled_startsAfterAPoint() {
        XCTAssertFalse(SubjectTitle.isScrolled(offsetY: -100, topInset: 100))
        XCTAssertFalse(SubjectTitle.isScrolled(offsetY: -99, topInset: 100), "1 pt is within rounding")
        XCTAssertTrue(SubjectTitle.isScrolled(offsetY: -98, topInset: 100))
        XCTAssertTrue(SubjectTitle.isScrolled(offsetY: 500, topInset: 100))
    }

    func testIsScrolled_bounceAtTheTopIsNotScrolled() {
        XCTAssertFalse(SubjectTitle.isScrolled(offsetY: -250, topInset: 100))
    }

    func testIsScrolled_bannerInsetMovesTheRestPosition() {
        XCTAssertFalse(SubjectTitle.isScrolled(offsetY: -130, topInset: 130))
        XCTAssertTrue(SubjectTitle.isScrolled(offsetY: -120, topInset: 130))
    }

    func testIsHidden_survivesAZeroZoomScale() {
        XCTAssertTrue(SubjectTitle.isHidden(offsetY: 1, topInset: 0, zoomScale: 0, subjectBottom: 1))
    }
}

@MainActor
final class WebViewControllerSubjectTests: XCTestCase {

    private func settle() async { try? await Task.sleep(for: .milliseconds(50)) }

    func testStartsVisible() {
        XCTAssertFalse(WebViewController().isSubjectHidden)
    }

    func testPublishesOnlyAfterTheCurrentUpdateEnds() async {
        let controller = WebViewController()
        controller.setSubjectHidden(true)
        XCTAssertFalse(controller.isSubjectHidden, "not while a view update may be running")
        await settle()
        XCTAssertTrue(controller.isSubjectHidden)
    }

    func testLatestValueWins() async {
        let controller = WebViewController()
        controller.setSubjectHidden(true)
        controller.setSubjectHidden(false)
        await settle()
        XCTAssertFalse(controller.isSubjectHidden)
    }

    func testUnchangedValueIsNotPublishedAgain() async {
        let controller = WebViewController()
        var changes = 0
        let cancellable = controller.$isSubjectHidden.dropFirst().sink { _ in changes += 1 }
        controller.setSubjectHidden(false)
        controller.setSubjectHidden(true)
        controller.setSubjectHidden(true)
        await settle()
        controller.setSubjectHidden(true)
        await settle()
        XCTAssertEqual(changes, 1)
        cancellable.cancel()
    }

    func testCanHideAgainAfterReset() async {
        let controller = WebViewController()
        controller.setSubjectHidden(true)
        await settle()
        controller.setSubjectHidden(false)
        await settle()
        controller.setSubjectHidden(true)
        await settle()
        XCTAssertTrue(controller.isSubjectHidden)
    }

    func testScrolledPublishesAfterTheCurrentUpdateEnds() async {
        let controller = WebViewController()
        controller.setScrolled(true)
        XCTAssertFalse(controller.isScrolled)
        await settle()
        XCTAssertTrue(controller.isScrolled)
        XCTAssertFalse(controller.isSubjectHidden, "independent of the subject")
    }

    func testScrolledAndSubjectAreIndependent() async {
        let controller = WebViewController()
        controller.setScrolled(true)
        controller.setSubjectHidden(true)
        await settle()
        controller.setSubjectHidden(false)
        await settle()
        XCTAssertTrue(controller.isScrolled)
        XCTAssertFalse(controller.isSubjectHidden)
    }

    func testResetClearsBothAndBeatsAPendingUpdate() async {
        let controller = WebViewController()
        controller.setScrolled(true)
        controller.setSubjectHidden(true)
        await settle()
        controller.resetScrollState()
        await settle()
        XCTAssertFalse(controller.isScrolled)
        XCTAssertFalse(controller.isSubjectHidden)

        controller.setScrolled(true)
        controller.resetScrollState()
        await settle()
        XCTAssertFalse(controller.isScrolled, "reset after the set wins")
    }

    func testBothChangesArePublishedTogether() async {
        let controller = WebViewController()
        var changes = 0
        let cancellable = controller.objectWillChange.sink { _ in changes += 1 }
        controller.setScrolled(true)
        controller.setSubjectHidden(true)
        await settle()
        XCTAssertEqual(changes, 2, "one change per property, from one scheduled update")
        cancellable.cancel()
    }
}
