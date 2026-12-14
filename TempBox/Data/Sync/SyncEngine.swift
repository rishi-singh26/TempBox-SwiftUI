//
//  SyncEngine.swift
//  TempBox — Core v5
//
//  Decides WHAT to fetch. MailTMClient does the HTTP, MailboxWriter does the storage.
//
//  • Per-account coalescing: 5 triggers in a row (pull-to-refresh, an SSE event,
//    a poll tick, app foreground…) cause at most one running sync + one follow-up.
//  • Incremental sync: fetch pages newest-first and stop at the first page that contains
//    a message we already have. Typical cost: 1 request.
//  • Full sync: every page, then flag local messages the server no longer has.
//    Runs on first sync, when the server total shrinks, and at most every 6h.
//  • Bodies are fetched lazily when a message is opened (plus a small prefetch of the
//    newest arrivals), never for every message on every refresh.
//

import Foundation

enum SyncMode: Int, Comparable, Sendable {
    case incremental = 0, full = 1
    static func < (a: SyncMode, b: SyncMode) -> Bool { a.rawValue < b.rawValue }
}

enum SyncPhase: Sendable, Equatable {
    case idle, syncing, failed(String)
}

actor SyncEngine {
    private let client: MailTMClient
    private let writer: MailboxWriter
    private let report: @Sendable (_ accountId: String, _ phase: SyncPhase) async -> Void

    private var running: [String: Task<Void, Never>] = [:]
    private var pending: [String: SyncMode] = [:]
    private var bodyFetches: [String: Task<Void, Error>] = [:]

    static let fullSyncInterval: TimeInterval = 6 * 60 * 60
    static let maxPages = 100           // 3,000 messages; mail.tm quota makes more unlikely
    static let bodyPrefetchCount = 3

    init(client: MailTMClient, writer: MailboxWriter,
         report: @escaping @Sendable (String, SyncPhase) async -> Void) {
        self.client = client
        self.writer = writer
        self.report = report
    }

    // MARK: Entry points

    /// Awaits until this account's data is at least as fresh as the request.
    func sync(_ accountId: String, mode: SyncMode = .incremental) async {
        if let task = running[accountId] {
            pending[accountId] = max(pending[accountId] ?? mode, mode)
            await task.value
            return
        }
        let task = Task { await self.loop(accountId, first: mode) }
        running[accountId] = task
        await task.value
    }

    /// Fire-and-forget variant for event handlers.
    nonisolated func schedule(_ accountId: String, mode: SyncMode = .incremental) {
        Task { await self.sync(accountId, mode: mode) }
    }

    /// Syncs many accounts with bounded concurrency (the rate limiter enforces 8 rps anyway,
    /// this just keeps memory and task count flat with hundreds of addresses).
    func syncAll(_ accountIds: [String], mode: SyncMode = .incremental, maxConcurrent: Int = 4) async {
        await withTaskGroup(of: Void.self) { group in
            var iterator = accountIds.makeIterator()
            for _ in 0..<maxConcurrent {
                guard let id = iterator.next() else { break }
                group.addTask { await self.sync(id, mode: mode) }
            }
            while await group.next() != nil {
                if let id = iterator.next() { group.addTask { await self.sync(id, mode: mode) } }
            }
        }
    }

    /// Detail screen calls this. Deduplicated per message.
    func ensureBody(remoteId: String, accountId: String) async throws {
        if try await writer.hasBody(remoteId: remoteId) { return }
        if let t = bodyFetches[remoteId] { return try await t.value }
        let t = Task {
            let dto = try await client.message(id: remoteId, accountId: accountId)
            try await writer.storeBody(dto)
        }
        bodyFetches[remoteId] = t
        defer { bodyFetches[remoteId] = nil }
        try await t.value
    }

    // MARK: Loop

    private func loop(_ accountId: String, first: SyncMode) async {
        var mode: SyncMode? = first
        while let current = mode {
            await perform(accountId, mode: current)
            mode = pending.removeValue(forKey: accountId)
        }
        running[accountId] = nil
    }

    private func perform(_ accountId: String, mode requested: SyncMode) async {
        await report(accountId, .syncing)
        do {
            let cursor = try await writer.syncCursor(addressId: accountId)
            let stale = cursor.lastFullSyncAt.map { Date.now.timeIntervalSince($0) > Self.fullSyncInterval } ?? true
            let mode: SyncMode = stale ? .full : requested

            var page = 1
            var serverIds = Set<String>()
            var inserted: [String] = []
            var remoteTotal = 0
            var reachedEnd = false

            while page <= Self.maxPages {
                try Task.checkCancellation()
                let coll = try await client.messages(accountId: accountId, page: page)
                remoteTotal = coll.totalItems
                serverIds.formUnion(coll.members.map(\.id))
                let r = try await writer.upsertHeaders(coll.members, addressId: accountId)
                inserted += r.insertedIds

                let lastPage = coll.members.count < MailTMClient.pageSize
                    || page * MailTMClient.pageSize >= coll.totalItems
                if lastPage { reachedEnd = true; break }
                if mode == .incremental && r.reachedKnownMessage { break }
                page += 1
            }

            // The server total went DOWN without us deleting anything locally:
            // something was deleted elsewhere (web UI, another device). Reconcile.
            if mode == .incremental && remoteTotal < cursor.remoteTotal {
                pending[accountId] = .full
            }

            // Stopping at `maxPages` leaves older mail unseen, not removed.
            if mode == .full && reachedEnd {
                try await writer.markRemovedFromRemote(addressId: accountId, serverIds: serverIds)
            }
            try await writer.recordSync(addressId: accountId, remoteTotal: remoteTotal, full: mode == .full)

            for id in inserted.prefix(Self.bodyPrefetchCount) {
                try? await ensureBody(remoteId: id, accountId: accountId)
            }
            await report(accountId, .idle)
        } catch is CancellationError {
            await report(accountId, .idle)
        } catch {
            await report(accountId, .failed(error.localizedDescription))
        }
    }
}
