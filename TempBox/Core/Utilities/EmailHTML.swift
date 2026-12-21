//
//  EmailHTML.swift
//  TempBox
//
//  HTML helpers for showing untrusted email content.
//

import Foundation

enum EmailHTML {
    /// Emails are untrusted: no scripts and no remote loads (fonts, frames, stylesheets).
    /// Remote images, which can also track that an email was opened, are blocked unless the user allows them.
    static func contentSecurityPolicy(allowRemoteImages: Bool = false) -> String {
        let images = allowRemoteImages ? "img-src https: data:" : "img-src data:"
        return #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; \#(images); style-src 'unsafe-inline'; font-src data:; form-action 'none'">"#
    }

    /// The HTML part, or the plain-text part (escaped, in a `<pre>`) when the email has no HTML.
    static func displayHTML(html: String?, text: String?) -> String? {
        if let html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return html
        }
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "<pre style=\"white-space: pre-wrap; word-wrap: break-word; font-family: -apple-system, sans-serif;\">\(text.htmlEscaped)</pre>"
        }
        return html
    }

    /// Sender and subject come from the email, so every value is escaped.
    static func header(senderName: String, senderAddress: String, subject: String,
                       dateText: String, isDark: Bool) -> String {
        
        let header: String
        let subHeader: String
        
        if !senderName.isEmpty {
            header = senderName.htmlEscaped
            subHeader = senderAddress.htmlEscaped
        } else {
            header = senderAddress.htmlEscaped
            subHeader = ""
        }
        let initials = (senderName.isEmpty ? senderAddress : senderName)
            .getInitials().htmlEscaped
        
        let backgroundColor = isDark ? "#1a1a1a" : "#ffffff"
        let textColor = isDark ? "#ffffff" : "#000000"
        
        let subHeaderHTML: String = {
            if subHeader.isEmpty {
                return ""
            } else {
                return """
                <a href="mailto:\(subHeader)" style="text-decoration:none; color: #e82845">
                    \(subHeader)
                </a>
                """
            }
        }()
        
        return """
        <div style="
            display: flex;
            align-items: center;
            padding: 5px 8px;
            background: \(backgroundColor);
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
        ">
            <div style="
                width: 45px;
                height: 45px;
                background: #007AFF;
                color: white;
                border-radius: 50%;
                display: flex;
                align-items: center;
                justify-content: center;
                margin-right: 8px;
                font-weight: bold;
            ">
                \(initials)
            </div>
            
            <div style="display: flex; flex-direction: column;">
                <span style="font-size: 16px; font-weight: 600; color: \(textColor);">
                    \(header)
                </span>
                <span style="font-size: 14px;">
                    \(subHeaderHTML)
                </span>
            </div>
            
            <div style="margin-left: auto; font-size: 12px; color: gray;">
                \(dateText)
            </div>
        </div>
        <h3 style="
            font-size: 20px !important;
            font-weight: bold !important;
            background: \(backgroundColor);
            color: \(textColor);
            margin: 0 !important;
            padding: 0 10px !important;
            padding:5px;
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;">
            \(subject.htmlEscaped)
        </h3>
        """
    }
}
