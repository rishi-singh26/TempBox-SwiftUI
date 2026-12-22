//
//  EmailNavigationPolicy.swift
//  TempBox
//
//  Decides what the email web view may navigate to. Emails are untrusted: the view
//  only ever shows the HTML the app gave it, and links leave the app after a confirmation.
//

import WebKit

enum EmailNavigationPolicy {
    enum Decision: Equatable {
        case allow
        /// Cancel, and offer to open the link outside the app.
        case openExternally
        case cancel
    }

    /// iOS reports the `#` of an in-page link percent-encoded; macOS does not.
    private static let anchorPrefixes = ["about:blank#", "about:blank%23"]
    static let externalSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    /// - Parameter isLoadingContent: the app's own `loadHTMLString` is in progress.
    static func decide(type: WKNavigationType, url: URL?, hasTargetFrame: Bool,
                       isLoadingContent: Bool) -> Decision {
        guard let url else { return .cancel }
        switch type {
        case .linkActivated:
            // A jump within the email (`#section`) scrolls in place.
            if hasTargetFrame && anchorPrefixes.contains(where: url.absoluteString.hasPrefix) { return .allow }
            return externalSchemes.contains(url.scheme?.lowercased() ?? "") ? .openExternally : .cancel
        case .other:
            // Our own load. A meta refresh is also `.other`, and must not get through.
            return isLoadingContent && hasTargetFrame && url.absoluteString == "about:blank" ? .allow : .cancel
        default:
            // Form submits, reload, back and forward.
            return .cancel
        }
    }
}
