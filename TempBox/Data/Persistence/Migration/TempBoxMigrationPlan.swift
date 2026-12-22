//
//  TempBoxMigrationPlan.swift
//  TempBox — Core v5
//
//  Extends the existing AddressMigrationPlan (V1 → V2 → V3 → V4 → V4.1) with V4.1 → V5 → V6.
//
//  V4.1 → V5 moves Message out of the CloudKit-synced store into the local mailbox store
//  and splits it into Message (row) + MessageBody (detail). A migration stage can only
//  see one store, so it is done in two steps:
//
//    1. willMigrate (V4.1 context): snapshot every message to a staging file on disk.
//       Nothing is deleted: dropping the entity removes the local rows, whereas explicit
//       deletes could be mirrored through CloudKit to devices still on the old version.
//    2. After the container opens, LegacyMessageImporter (a @ModelActor) reads the
//       staging file into the mailbox store, saves, and only then deletes the file.
//

import Foundation
import SwiftData

enum TempBoxMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [AddressSchemaV1.self, AddressSchemaV2.self, AddressSchemaV3.self,
         AddressSchemaV4.self, AddressSchemaV41.self,
         TempBoxSchemaV5.self, TempBoxSchemaV6.self]
    }

    static var stages: [MigrationStage] {
        [AddressMigrationPlan.migrateV1toV2,
         AddressMigrationPlan.migrateV2toV3,
         AddressMigrationPlan.migrateV3toV4,
         AddressMigrationPlan.migrateV4toV41,
         migrateV41toV5,
         migrateV5toV6]
    }

    /// Adds `Address.blocksRemoteImages`.
    static let migrateV5toV6 = MigrationStage.lightweight(
        fromVersion: TempBoxSchemaV5.self,
        toVersion: TempBoxSchemaV6.self
    )

    static let migrateV41toV5 = MigrationStage.custom(
        fromVersion: AddressSchemaV41.self,
        toVersion: TempBoxSchemaV5.self,
        willMigrate: { context in
            let old = try context.fetch(FetchDescriptor<AddressSchemaV41.Message>())
            guard !old.isEmpty else { return }

            let snapshots = old.map { m in
                LegacyMessageSnapshot(
                    remoteId: m.remoteId,
                    addressId: m.address?.id ?? m.accountId,
                    fromName: m.fromName ?? "",
                    fromAddress: m.fromAddress,
                    to: m.to,
                    cc: m.cc,
                    bcc: m.bcc,
                    subject: m.subject,
                    intro: m.intro ?? "",
                    html: m.html,
                    text: m.text,
                    seen: m.seen,
                    hasAttachments: m.hasAttachments,
                    attachments: (m.attachments ?? []).map {
                        AttachmentInfo(id: $0.id, filename: $0.filename, contentType: $0.contentType,
                                       size: $0.size, downloadPath: $0.downloadUrl)
                    },
                    size: m.size,
                    isRemovedFromRemote: m.isRemovedFromRemote,
                    createdAt: m.createdAt,
                    updatedAt: m.updatedAt,
                    downloadUrl: m.downloadUrl
                )
            }
            try LegacyMessageSnapshot.write(snapshots, to: LegacyMessageSnapshot.stagingURL(for: context.container))
        },
        didMigrate: nil
    )
}

// MARK: - Staging snapshot

struct LegacyMessageSnapshot: Codable, Sendable {
    var remoteId: String
    var addressId: String
    var fromName: String
    var fromAddress: String
    /// V4.1 flattened address lists: "name::address:::name::address"
    var to: String
    var cc: String?
    var bcc: String?
    var subject: String
    var intro: String
    var html: [String]?
    var text: String?
    var seen: Bool
    var hasAttachments: Bool
    var attachments: [AttachmentInfo]
    var size: Int
    var isRemovedFromRemote: Bool
    var createdAt: String
    var updatedAt: String
    var downloadUrl: String

    /// Next to the store being migrated.
    static func stagingURL(for container: ModelContainer) -> URL {
        let directory = container.configurations.first?.url.deletingLastPathComponent()
            ?? .applicationSupportDirectory
        return directory.appending(path: "legacy-messages.json")
    }

    static func write(_ items: [LegacyMessageSnapshot], to url: URL) throws {
        try JSONEncoder().encode(items).write(to: url, options: .atomic)
    }

    static func read(from url: URL) -> [LegacyMessageSnapshot]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([LegacyMessageSnapshot].self, from: data)
    }

    static func addresses(from flattened: String?) -> [MailboxDTO] {
        guard let flattened, !flattened.isEmpty else { return [] }
        return flattened.components(separatedBy: ":::").map { entry in
            let parts = entry.components(separatedBy: "::")
            return MailboxDTO(name: parts.count > 1 ? parts[0] : "", address: parts.last ?? "")
        }
    }
}

// MARK: - Importer (runs once, off the main thread)

@ModelActor
actor LegacyMessageImporter {
    func importIfNeeded() async throws {
        let url = LegacyMessageSnapshot.stagingURL(for: modelContainer)
        guard let items = LegacyMessageSnapshot.read(from: url) else { return }

        // Skip rows saved by an earlier run that stopped before removing the file.
        let ids = items.map(\.remoteId)
        let existing = try modelContext.fetch(FetchDescriptor<Message>(
            predicate: #Predicate { ids.contains($0.remoteId) }))
        var seen = Set(existing.map(\.remoteId))

        for s in items where seen.insert(s.remoteId).inserted {
            let msg = Message(remoteId: s.remoteId, addressId: s.addressId)
            modelContext.insert(msg)
            msg.senderName = s.fromName
            msg.senderAddress = s.fromAddress
            msg.subject = s.subject
            msg.intro = s.intro
            msg.receivedAt = MailDate.parse(s.createdAt) ?? .distantPast
            msg.remoteUpdatedAt = MailDate.parse(s.updatedAt) ?? .distantPast
            msg.isSeen = s.seen
            msg.hasAttachments = s.hasAttachments
            msg.size = s.size
            msg.isRemovedFromRemote = s.isRemovedFromRemote
            msg.searchKey = SearchKey.fold(s.subject, s.fromName, s.fromAddress, s.intro)

            if s.html != nil || s.text != nil {
                let body = MessageBody(messageRemoteId: s.remoteId)
                body.html = s.html?.joined().data(using: .utf8)
                body.text = s.text
                body.to = LegacyMessageSnapshot.addresses(from: s.to)
                body.cc = LegacyMessageSnapshot.addresses(from: s.cc)
                body.bcc = LegacyMessageSnapshot.addresses(from: s.bcc)
                body.attachments = s.attachments
                body.downloadPath = s.downloadUrl
                msg.body = body
            }
        }
        try modelContext.save()

        let writer = MailboxWriter(modelContainer: modelContainer)
        for id in Set(items.map(\.addressId)) {
            try await writer.recomputeCounters(addressId: id)
        }
        try FileManager.default.removeItem(at: url)
    }
}
