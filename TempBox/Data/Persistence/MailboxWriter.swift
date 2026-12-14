//
//  MailboxWriter.swift
//  TempBox — Core v5
//
//  The ONLY writer of mailbox data. Runs on its own background ModelContext.
//
//  Rules:
//   • Accepts and returns Sendable DTOs / ids only. Never hands a @Model across actors.
//   • One fetch per batch to find existing rows (IN query on an indexed column),
//     never `array.first(where:)` inside a loop.
//   • One save per batch. Each save is one merge into the main context, i.e. one
//     @Query refresh, instead of one refresh per message.
//   • Only touches properties whose values actually changed, so unchanged rows
//     don't trigger SwiftUI updates.
//

import Foundation
import SwiftData

struct UpsertResult: Sendable {
    var insertedIds: [String] = []
    var updatedCount = 0
    /// True when the page contained at least one message we already had,
    /// so older pages don't need fetching during an incremental sync.
    var reachedKnownMessage = false
}

struct SyncCursor: Sendable {
    var lastFullSyncAt: Date?
    var lastEventId: String?
    var remoteTotal: Int
}

/// Not `@ModelActor`: that macro runs on whichever queue created it, and this is
/// created on the main actor.
actor MailboxWriter {
    private let queue = DispatchSerialQueue(label: "in.rishisingh.tempbox.mailbox-writer", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let modelContainer: ModelContainer
    /// Lazy so that it is created on `queue`.
    private lazy var modelContext = ModelContext(modelContainer)

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    // MARK: Headers (list data)

    func upsertHeaders(_ items: [MessageSummaryDTO], addressId: String) throws -> UpsertResult {
        guard !items.isEmpty else { return UpsertResult() }
        let ids = items.map(\.id)
        let existing = try fetchMessages(remoteIds: ids)
        var byId = Dictionary(existing.map { ($0.remoteId, $0) }, uniquingKeysWith: { first, _ in first })

        var result = UpsertResult()
        for dto in items {
            if let msg = byId[dto.id] {
                result.reachedKnownMessage = true
                if apply(dto, to: msg) { result.updatedCount += 1 }
            } else {
                let msg = Message(remoteId: dto.id, addressId: addressId)
                _ = apply(dto, to: msg)
                modelContext.insert(msg)
                byId[dto.id] = msg
                result.insertedIds.append(dto.id)
            }
        }
        if modelContext.hasChanges { try modelContext.save() }
        if !result.insertedIds.isEmpty || result.updatedCount > 0 {
            try recomputeCounters(addressId: addressId)
        }
        return result
    }

    /// After a FULL sync: anything local that the server didn't return is flagged, not deleted.
    func markRemovedFromRemote(addressId: String, serverIds: Set<String>) throws {
        let descriptor = FetchDescriptor<Message>(
            predicate: #Predicate { $0.addressId == addressId && !$0.isRemovedFromRemote }
        )
        var changed = false
        for msg in try modelContext.fetch(descriptor) where !serverIds.contains(msg.remoteId) {
            msg.isRemovedFromRemote = true
            changed = true
        }
        if changed { try modelContext.save() }
    }

    // MARK: Body (detail data)

    func storeBody(_ dto: MessageDetailDTO) throws {
        guard let msg = try fetchMessages(remoteIds: [dto.id]).first else { return }
        let body = msg.body ?? {
            let b = MessageBody(messageRemoteId: dto.id)
            msg.body = b
            return b
        }()
        body.html = dto.html?.joined().data(using: .utf8)
        body.text = dto.text
        body.to = dto.to.map { MailboxDTO(name: $0.name ?? "", address: $0.address) }
        body.cc = (dto.cc ?? []).map { MailboxDTO(name: $0.name ?? "", address: $0.address) }
        body.bcc = (dto.bcc ?? []).map { MailboxDTO(name: $0.name ?? "", address: $0.address) }
        body.attachments = (dto.attachments ?? []).map {
            AttachmentInfo(id: $0.id, filename: $0.filename, contentType: $0.contentType,
                           size: $0.size, downloadPath: $0.downloadUrl)
        }
        body.downloadPath = dto.downloadUrl
        body.fetchedAt = .now
        let seenChanged = msg.isSeen != dto.seen
        if seenChanged { msg.isSeen = dto.seen }
        try modelContext.save()
        if seenChanged { try recomputeCounters(addressId: msg.addressId) }
    }

    func hasBody(remoteId: String) throws -> Bool {
        var d = FetchDescriptor<MessageBody>(predicate: #Predicate { $0.messageRemoteId == remoteId })
        d.fetchLimit = 1
        return try modelContext.fetchCount(d) > 0
    }

    // MARK: User mutations (optimistic; caller reverts on server failure)

    @discardableResult
    func setSeen(remoteId: String, seen: Bool) throws -> Bool {
        guard let msg = try fetchMessages(remoteIds: [remoteId]).first else { return false }
        let previous = msg.isSeen
        guard previous != seen else { return previous }
        msg.isSeen = seen
        try modelContext.save()
        try recomputeCounters(addressId: msg.addressId)
        return previous
    }

    func delete(remoteId: String) throws -> MessageSummaryDTO? {
        guard let msg = try fetchMessages(remoteIds: [remoteId]).first else { return nil }
        let snapshot = MessageSummaryDTO(msg)
        let addressId = msg.addressId
        // The server total drops too; keep the cursor in step so the next sync doesn't
        // mistake this for a deletion made elsewhere and run a full sync.
        if !msg.isRemovedFromRemote {
            let state = try state(for: addressId)
            if state.remoteTotal > 0 { state.remoteTotal -= 1 }
        }
        modelContext.delete(msg)
        try modelContext.save()
        try recomputeCounters(addressId: addressId)
        return snapshot
    }

    func deleteAll(addressId: String) throws {
        // Object by object: a batch delete fails on the Message -> MessageBody relationship.
        let messages = FetchDescriptor<Message>(predicate: #Predicate { $0.addressId == addressId })
        for message in try modelContext.fetch(messages) { modelContext.delete(message) }
        let states = FetchDescriptor<MailboxState>(predicate: #Predicate { $0.addressId == addressId })
        for state in try modelContext.fetch(states) { modelContext.delete(state) }
        try modelContext.save()
    }

    // MARK: Counters + sync cursor

    func recomputeCounters(addressId: String) throws {
        let total = try modelContext.fetchCount(
            FetchDescriptor<Message>(predicate: #Predicate { $0.addressId == addressId }))
        let unread = try modelContext.fetchCount(
            FetchDescriptor<Message>(predicate: #Predicate { $0.addressId == addressId && !$0.isSeen }))
        let state = try state(for: addressId)
        if state.totalCount != total { state.totalCount = total }
        if state.unreadCount != unread { state.unreadCount = unread }
        if modelContext.hasChanges { try modelContext.save() }
    }

    func recordSync(addressId: String, remoteTotal: Int?, full: Bool) throws {
        let state = try state(for: addressId)
        state.lastSyncAt = .now
        if full { state.lastFullSyncAt = .now }
        if let remoteTotal { state.remoteTotal = remoteTotal }
        try modelContext.save()
    }

    func recordEventId(_ id: String, addressId: String) throws {
        let state = try state(for: addressId)
        state.lastEventId = id
        try modelContext.save()
    }

    func syncCursor(addressId: String) throws -> SyncCursor {
        let s = try state(for: addressId)
        return SyncCursor(lastFullSyncAt: s.lastFullSyncAt, lastEventId: s.lastEventId, remoteTotal: s.remoteTotal)
    }

    // MARK: Private

    private func fetchMessages(remoteIds: [String]) throws -> [Message] {
        try modelContext.fetch(FetchDescriptor<Message>(
            predicate: #Predicate { remoteIds.contains($0.remoteId) }))
    }

    private func state(for addressId: String) throws -> MailboxState {
        var d = FetchDescriptor<MailboxState>(predicate: #Predicate { $0.addressId == addressId })
        d.fetchLimit = 1
        if let s = try modelContext.fetch(d).first { return s }
        let s = MailboxState(addressId: addressId)
        modelContext.insert(s)
        return s
    }

    /// Returns true if anything changed.
    private func apply(_ dto: MessageSummaryDTO, to msg: Message) -> Bool {
        var changed = false
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<Message, T>, _ v: T) {
            if msg[keyPath: kp] != v { msg[keyPath: kp] = v; changed = true }
        }
        set(\.senderName, dto.from.name ?? "")
        set(\.senderAddress, dto.from.address)
        set(\.subject, dto.subject)
        set(\.intro, dto.intro ?? "")
        set(\.receivedAt, dto.createdAt)
        set(\.remoteUpdatedAt, dto.updatedAt)
        set(\.isSeen, dto.seen)
        set(\.hasAttachments, dto.hasAttachments)
        set(\.size, dto.size)
        set(\.isRemovedFromRemote, false)
        set(\.searchKey, SearchKey.fold(dto.subject, dto.from.name ?? "", dto.from.address, dto.intro ?? ""))
        return changed
    }
}

extension MessageSummaryDTO {
    /// Snapshot used to restore a row if a server delete fails.
    init(_ m: Message) {
        self.init(id: m.remoteId, accountId: m.addressId,
                  from: .init(name: m.senderName, address: m.senderAddress),
                  subject: m.subject, intro: m.intro, seen: m.isSeen,
                  hasAttachments: m.hasAttachments, size: m.size,
                  createdAt: m.receivedAt, updatedAt: m.remoteUpdatedAt)
    }
}
