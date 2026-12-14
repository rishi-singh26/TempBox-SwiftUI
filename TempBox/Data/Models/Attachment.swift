//
//  Attachment.swift
//  TempBox
//

import Foundation

/// Stored inside `Message` in schema versions up to V4.1. Changing its shape breaks migration.
struct Attachment: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let filename: String
    let contentType: String
    let disposition: String
    let transferEncoding: String
    let related: Bool
    let size: Int
    let downloadUrl: String

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Attachment, rhs: Attachment) -> Bool {
        lhs.id == rhs.id
    }
}

extension AttachmentInfo {
    var iconForAttachment: String {
        let contentType = contentType.lowercased()
        let filename = filename.lowercased()

        if contentType.hasPrefix("image/") {
            return "photo"
        } else if contentType == "application/pdf" || filename.hasSuffix(".pdf") {
            return "doc.richtext"
        } else if contentType.hasPrefix("text/") || filename.hasSuffix(".txt") {
            return "doc.text"
        } else if contentType.contains("zip") || contentType.contains("archive") {
            return "archivebox"
        } else if contentType.contains("video/") {
            return "video"
        } else if contentType.contains("audio/") {
            return "music.note"
        } else {
            return "doc"
        }
    }

    var sizeString: String {
        var unit = SizeUnit.KB
        if size > 1024 {
            unit = SizeUnit.MB
        }
        return String(ByteConverterService(kiloBytes: Double(size)).toHumanReadable(unit: unit))
    }
}

struct AttachmentDownload {
    let fileURL: URL
    let fileData: Data
    let filename: String
    let contentType: String
    let messageId: String
    let attachmentId: String
    
    var fileExtension: String {
        return (filename as NSString).pathExtension.lowercased()
    }
    
    var isImage: Bool {
        return contentType.hasPrefix("image/") || ["jpg", "jpeg", "png", "gif", "bmp", "webp"].contains(fileExtension)
    }
    
    var isPDF: Bool {
        return contentType == "application/pdf" || fileExtension == "pdf"
    }
    
    var isText: Bool {
        return contentType.hasPrefix("text/") || ["txt", "md", "json", "xml", "html", "css", "js"].contains(fileExtension)
    }
    
    var isPreviewable: Bool {
        return isImage || isPDF || isText
    }
    
    func cleanupTemporaryFile() {
        try? FileManager.default.removeItem(at: fileURL)
        // Downloads live in a UUID-named folder of their own.
        let folder = fileURL.deletingLastPathComponent()
        if UUID(uuidString: folder.lastPathComponent) != nil {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
