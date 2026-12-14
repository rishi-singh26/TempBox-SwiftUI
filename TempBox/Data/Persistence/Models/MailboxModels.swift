//
//  MailboxModels.swift
//  TempBox — Core v5
//
//  The "mailbox" store: a local-only cache of server data (no CloudKit).
//  Everything here can be re-downloaded from mail.tm, so it can be wiped
//  and rebuilt at any time.
//
//  Design rules that make the list screen fast:
//   1. `Message` holds ONLY what a list row renders. No HTML, no text body,
//      no attachments. Rows never fault in megabytes of HTML.
//   2. Heavy content lives in `MessageBody` (1:1, loaded only by the detail screen),
//      with HTML in external storage.
//   3. Dates are real `Date`s, parsed once at ingest. Never parsed in a view.
//   4. `addressId` is a plain indexed String, not a relationship, so list queries are
//      a single indexed SQLite fetch with ORDER BY in the database.
//   5. `searchKey` is pre-folded at ingest so search is a single CONTAINS on one column.
//   6. Counts live in `MailboxState`, maintained by the writer, so the home screen
//      never loads messages just to show a badge.
//

import Foundation
import SwiftData

extension TempBoxSchemaV5 {

    // MARK: Message (list-row projection)

    @Model
    final class Message {
        #Index<Message>(
            [\.remoteId],
            [\.addressId, \.receivedAt],
            [\.receivedAt],
            [\.addressId, \.isSeen]
        )

        var remoteId: String = ""          // mail.tm message id
        var addressId: String = ""         // mail.tm account id (== Address.id)
        var senderName: String = ""
        var senderAddress: String = ""
        var subject: String = ""
        var intro: String = ""
        var receivedAt: Date = Date.distantPast
        var remoteUpdatedAt: Date = Date.distantPast
        var isSeen: Bool = false
        var hasAttachments: Bool = false
        var size: Int = 0
        /// The server no longer has this message; we keep the local copy.
        var isRemovedFromRemote: Bool = false
        /// lowercased, diacritic-folded "subject sender-name sender-address intro"
        var searchKey: String = ""

        @Relationship(deleteRule: .cascade, inverse: \MessageBody.message)
        var body: MessageBody?

        init(remoteId: String, addressId: String) {
            self.remoteId = remoteId
            self.addressId = addressId
        }

        var senderDisplay: String { senderName.isEmpty ? senderAddress : senderName }
        var createdAtFormatted: String { receivedAt.formatRelativeString() }
    }

    // MARK: MessageBody (detail-only)

    @Model
    final class MessageBody {
        #Index<MessageBody>([\.messageRemoteId])

        var messageRemoteId: String = ""
        /// HTML parts joined. Stored outside the SQLite row.
        @Attribute(.externalStorage) var html: Data? = nil
        var text: String? = nil
        var to: [MailboxDTO] = []
        var cc: [MailboxDTO] = []
        var bcc: [MailboxDTO] = []
        var attachments: [AttachmentInfo] = []
        var downloadPath: String = ""
        var fetchedAt: Date = Date.now

        var message: Message?

        init(messageRemoteId: String) {
            self.messageRemoteId = messageRemoteId
        }

        var htmlString: String? { html.flatMap { String(data: $0, encoding: .utf8) } }
    }

    // MARK: MailboxState (per-address counters + sync cursor)

    @Model
    final class MailboxState {
        #Index<MailboxState>([\.addressId])

        var addressId: String = ""
        var totalCount: Int = 0
        var unreadCount: Int = 0
        var remoteTotal: Int = 0
        var lastSyncAt: Date? = nil
        var lastFullSyncAt: Date? = nil
        /// Last Mercure event id seen; sent as Last-Event-ID on reconnect.
        var lastEventId: String? = nil

        init(addressId: String) { self.addressId = addressId }
    }
}

typealias Message = TempBoxSchemaV5.Message
typealias MessageBody = TempBoxSchemaV5.MessageBody
typealias MailboxState = TempBoxSchemaV5.MailboxState

// MARK: - Value types stored as composite attributes

struct AttachmentInfo: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var filename: String
    var contentType: String
    var size: Int
    var downloadPath: String
}

struct MailboxDTO: Codable, Hashable, Sendable {
    var name: String
    var address: String
}

// MARK: - Search key folding (used at ingest AND for the query string)

enum SearchKey {
    static func fold(_ parts: String...) -> String {
        parts.joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
