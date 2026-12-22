//
//  EmailHTML.swift
//  TempBox
//
//  Builds the page shown for an email. Email content is untrusted.
//

import Foundation

enum EmailHTML {
    /// How the email wants to look; decides how the page is themed.
    enum Appearance: Equatable {
        /// Plain text, or HTML with no styling of its own: follows the app's light or dark theme.
        case plain
        /// Has its own colours (most newsletters): shown as designed, on light.
        case styled
        /// Declares that it supports dark mode: left to adapt itself.
        case adaptive
    }

    /// Where the page is shown. Desktop keeps a sticky header card; mobile scrolls a flat header
    /// with the email, like Apple Mail.
    enum Layout: Equatable {
        case desktop
        case mobile
    }

    /// Emails are untrusted: no scripts and no remote loads (fonts, frames, stylesheets).
    /// Remote images, which can also track that an email was opened, are blocked unless the user allows them.
    static func contentSecurityPolicy(allowRemoteImages: Bool = false) -> String {
        // The app's own scheme serves the email's attached pictures.
        let own = InlineImageSchemeHandler.scheme
        let images = allowRemoteImages ? "img-src https: data: \(own):" : "img-src data: \(own):"
        return #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; \#(images); style-src 'unsafe-inline'; font-src data:; form-action 'none'">"#
    }

    private static let remoteImagePattern = try! NSRegularExpression(
        pattern: #"<img\b[^>]*\bsrc(?:set)?\s*=\s*["']?\s*https:|\bbackground\s*=\s*["']?\s*https:|url\(\s*["']?\s*https:"#,
        options: [.caseInsensitive])

    /// Whether the email points at images on the web, which stay blocked until the user allows them.
    static func hasRemoteImages(_ html: String?) -> Bool {
        guard let html else { return false }
        return remoteImagePattern.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) != nil
    }

    // MARK: - Page

    /// The whole page: security policy, layout rules, the sender header, then the email itself.
    ///
    /// The email is placed inside our `<body>`. The parser merges the attributes of its own
    /// `<html>` and `<body>` into ours and applies its styles, so no markup has to be rewritten.
    static func document(html: String?, text: String?, senderName: String, senderAddress: String,
                         subject: String, dateText: String, allowRemoteImages: Bool,
                         layout: Layout = .desktop) -> String {
        let content: String
        let look: Appearance
        if let html, !isBlank(html) {
            content = rewriteInlineImages(html)
            look = appearance(ofHTML: html)
        } else if let text, !isBlank(text) {
            content = #"<pre class="tb-text">\#(text.htmlEscaped)</pre>"#
            look = .plain
        } else {
            content = #"<p class="tb-empty">This email has no content.</p>"#
            look = .plain
        }
        let headerHTML = header(senderName: senderName, senderAddress: senderAddress,
                                subject: subject, dateText: dateText, layout: layout, appearance: look)
        // Plain content gets margins of its own; styled content keeps the browser's default.
        let (open, close) = look == .plain ? (#"<div class="tb-content">"#, "</div>") : ("", "")

        // The doctype keeps newsletters out of full quirks mode without the image gaps of standards mode.
        return """
        <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
        <html><head>
        \(contentSecurityPolicy(allowRemoteImages: allowRemoteImages))
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width">
        <style>\(css(for: look))</style>
        </head><body>
        \(headerHTML)
        \(open)\(content)\(close)
        </body></html>
        """
    }

    private static let inlineImagePattern = try! NSRegularExpression(
        pattern: #"(\bsrc\s*=\s*["']?\s*)attachment:"#, options: [.caseInsensitive])

    /// mail.tm turns `cid:` pictures into `attachment:<id>`. Those are loaded through the app's own scheme.
    static func rewriteInlineImages(_ html: String) -> String {
        inlineImagePattern.stringByReplacingMatches(
            in: html, range: NSRange(html.startIndex..., in: html),
            withTemplate: "$1\(InlineImageSchemeHandler.scheme)://inline/")
    }

    private static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Appearance

    private static let adaptivePattern = try! NSRegularExpression(
        pattern: #"prefers-color-scheme\s*:\s*dark|<meta[^>]+name\s*=\s*["']?color-scheme[^>]*dark"#,
        options: .caseInsensitive)
    private static let stylingPattern = try! NSRegularExpression(
        pattern: #"<style[\s>]|\sstyle\s*=|\sbgcolor\s*=|\scolor\s*=|\sbackground\s*="#,
        options: .caseInsensitive)

    static func appearance(ofHTML html: String) -> Appearance {
        let range = NSRange(html.startIndex..., in: html)
        if adaptivePattern.firstMatch(in: html, range: range) != nil { return .adaptive }
        return stylingPattern.firstMatch(in: html, range: range) != nil ? .styled : .plain
    }

    private static func css(for appearance: Appearance) -> String {
        // `color-scheme` sets the default page and text colours. Nothing here paints `body` for
        // styled or adaptive emails: a `bgcolor` attribute would lose to any such rule.
        let scheme: String
        let colors: String
        switch appearance {
        case .plain:
            scheme = "light dark"
            colors = """
            html { background: #ffffff; color: #000000; }
            a { color: #0066cc; }
            @media (prefers-color-scheme: dark) {
              html { background: #1a1a1a; color: #ffffff; }
              a { color: #66b3ff; }
            }
            @media print { html { background: #ffffff; color: #000000; } a { color: #0066cc; } }
            .tb-content { padding: 8px 16px 16px; font: -apple-system-body; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
            .tb-text { white-space: pre-wrap; overflow-wrap: break-word; font-family: inherit; margin: 0; }
            .tb-empty { color: gray; }
            """
        case .styled:
            scheme = "light"
            colors = ""
        case .adaptive:
            scheme = "light dark"
            colors = ""
        }
        return """
        :root { color-scheme: \(scheme); }
        html > body { display: block !important; overflow-wrap: break-word; }
        img { max-width: 100% !important; }
        img[width][height] { object-fit: contain; }
        \(colors)
        """
    }

    // MARK: - Header

    /// Sender and subject come from the email, so every value is escaped.
    ///
    /// It lives in a shadow root: the email's own CSS cannot hide, move or restyle it.
    static func header(senderName: String, senderAddress: String, subject: String,
                       dateText: String, layout: Layout = .desktop,
                       appearance: Appearance = .plain) -> String {
        let name = senderName.isEmpty ? senderAddress : senderName
        let address = senderName.isEmpty ? "" : senderAddress
        let addressHTML = address.isEmpty ? "" : """
        <a href="mailto:\(address.htmlEscaped)">\(address.htmlEscaped)</a>
        """

        return """
        <tempbox-header><template shadowrootmode="open"><style>\(headerCSS(layout: layout, appearance: appearance))</style>
        <div class="card">
            <div class="top">
                <div class="avatar">\(name.getInitials().htmlEscaped)</div>
                <div class="who">
                    <span class="name">\(name.htmlEscaped)</span>
                    <span class="addr">\(addressHTML)</span>
                </div>
                <div class="date">\(dateText.htmlEscaped)</div>
            </div>
            <div class="subject">\(subject.htmlEscaped)</div>
        </div>
        </template></tempbox-header>
        """
    }

    private static func headerCSS(layout: Layout, appearance: Appearance) -> String {
        switch layout {
        case .desktop: return desktopHeaderCSS
        case .mobile: return mobileHeaderCSS(appearance: appearance)
        }
    }

    private static let desktopHeaderCSS = """
    :host { all: initial !important; display: block !important;
            position: sticky !important; top: 0 !important; z-index: 2147483647 !important; }
    * { box-sizing: border-box; }
    .card { padding: 8px 12px 10px; background: #f5f5f7; color: #000000;
            border-bottom: 1px solid rgba(128,128,128,0.25); font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
    .top { display: flex; align-items: center; gap: 8px; }
    .avatar { width: 45px; height: 45px; flex: none; border-radius: 50%; background: #007AFF; color: #ffffff;
              display: flex; align-items: center; justify-content: center; font-weight: bold; }
    .who { display: flex; flex-direction: column; min-width: 0; }
    .name { font-size: 16px; font-weight: 600; overflow-wrap: anywhere; }
    .addr { font-size: 14px; overflow-wrap: anywhere; }
    .addr a { color: #e82845; text-decoration: none; }
    .date { margin-left: auto; font-size: 12px; color: gray; white-space: nowrap; }
    .subject { margin-top: 8px; font-size: 20px; font-weight: bold; overflow-wrap: anywhere; }
    @media (prefers-color-scheme: dark) {
      .card { background: #2a2a2c; color: #ffffff; }
    }
    @media print {
      :host { position: static !important; }
      .card { background: #f5f5f7; color: #000000; }
    }
    """

    /// Flat and not sticky. It has its own background because the page can be forced light:
    /// styled emails stay light in dark mode, the others follow the theme.
    private static func mobileHeaderCSS(appearance: Appearance) -> String {
        let dark = appearance == .styled ? "" : """
        @media (prefers-color-scheme: dark) {
          .card { background: #1a1a1a; color: #ffffff; }
        }
        """
        return """
        :host { all: initial !important; display: block !important; position: static !important; }
        * { box-sizing: border-box; }
        .card { padding: 12px 16px 8px; background: #ffffff; color: #000000;
                font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
        .top { display: flex; align-items: center; gap: 10px; padding-bottom: 12px;
               border-bottom: 1px solid rgba(128,128,128,0.3); }
        .avatar { width: 44px; height: 44px; flex: none; border-radius: 10px; background: #007AFF; color: #ffffff;
                  display: flex; align-items: center; justify-content: center; font-weight: bold; }
        .who { display: flex; flex-direction: column; min-width: 0; }
        .name { font-size: 16px; font-weight: 600; overflow-wrap: anywhere; }
        .addr { font-size: 14px; overflow-wrap: anywhere; }
        .addr a { color: #e82845; text-decoration: none; }
        .date { margin-left: auto; align-self: flex-start; font-size: 13px; color: gray; white-space: nowrap; }
        .subject { margin-top: 16px; font-size: 22px; font-weight: 700; overflow-wrap: anywhere; }
        \(dark)
        @media print { .card { background: #ffffff; color: #000000; } }
        """
    }
}
