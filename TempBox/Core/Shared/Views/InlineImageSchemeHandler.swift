//
//  InlineImageSchemeHandler.swift
//  TempBox
//

import Foundation
import WebKit

/// What the handler may serve: the open email's own attachments, and how to fetch one.
struct InlineImageSource {
    var attachments: [AttachmentInfo]
    var load: @MainActor (AttachmentInfo) async -> Data?
}

/// Shows pictures that are part of the email (mail.tm rewrites `cid:` to `attachment:<id>`).
/// They come from the mail.tm server, never from the sender, so they are shown even when remote images are blocked.
@MainActor
final class InlineImageSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "tempbox-attachment"
    /// Largest picture shown inline.
    nonisolated static let maxBytes = 15 * 1024 * 1024

    var source: InlineImageSource?
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var cache: [String: Data] = [:]

    /// Raster pictures only. SVG can carry markup, and nothing else belongs in an `<img>`.
    nonisolated static func isAllowed(contentType: String) -> Bool {
        let type = contentType.split(separator: ";").first.map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        } ?? ""
        return ["image/jpeg", "image/jpg", "image/png", "image/gif", "image/webp",
                "image/heic", "image/heif", "image/bmp"].contains(type)
    }

    /// The attachment id a page URL asks for, if it is one of ours.
    nonisolated static func attachmentId(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let id = url.lastPathComponent
        return id.isEmpty || id == "/" ? nil : id
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        guard let url = urlSchemeTask.request.url, let id = Self.attachmentId(from: url),
              let source, let attachment = source.attachments.first(where: { $0.id == id }),
              Self.isAllowed(contentType: attachment.contentType) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            let data: Data?
            if let cached = cache[id] {
                data = cached
            } else {
                data = await source.load(attachment)
            }
            // The page may have stopped this request while the download ran: a stopped task must not be touched.
            guard !Task.isCancelled, tasks[key] != nil else { return }
            tasks[key] = nil
            guard let data, data.count <= Self.maxBytes else {
                urlSchemeTask.didFailWithError(URLError(.cannotDecodeContentData))
                return
            }
            cache[id] = data
            let mime = attachment.contentType.split(separator: ";").first.map(String.init) ?? "image/jpeg"
            urlSchemeTask.didReceive(URLResponse(url: url, mimeType: mime,
                                                 expectedContentLength: data.count, textEncodingName: nil))
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        }
        tasks[key] = task
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        tasks[key]?.cancel()
        tasks[key] = nil
    }
}
