//
//  RealtimeCoordinator.swift
//  TempBox — Core v5
//
//  Owns one Mercure SSE connection per live account and the fallback polling loop.
//
//  Lifecycle
//  ─────────
//   scene .active      → start(): connect live accounts, start poller, catch-up sync
//   scene .background  → stop():  cancel every stream (iOS would kill them anyway);
//                                  BackgroundRefresh takes over
//   network restored   → start() again (idempotent)
//   address added / archived / deleted → setAccounts(ids)
//
//  Each connection
//  ───────────────
//   connect → on open: incremental sync (covers anything missed while disconnected)
//           → on event: record Last-Event-ID, debounce 400 ms, incremental sync
//           → on drop:  exponential backoff 1s,2s,4s…60s (+jitter), reset after a healthy
//                       connection; 401 → refresh token once, then reconnect
//
//  Budget
//  ──────
//  Each account needs its own token, so Mercure cannot multiplex accounts onto one
//  connection. Live streams are capped (default 12). Accounts beyond the cap, and any
//  account whose stream is down, are covered by the poller (incremental sync every 60 s
//  in the foreground, which is usually one request).
//

import Foundation

enum LiveStatus: Sendable, Equatable {
    case offline, connecting, live, backingOff(seconds: Int), polling
}

actor RealtimeCoordinator {
    private let mercure: MercureClient
    private let client: MailTMClient
    private let credentials: CredentialStore
    private let sync: SyncEngine
    private let writer: MailboxWriter
    private let report: @Sendable (String, LiveStatus) async -> Void

    private var streams: [String: Task<Void, Never>] = [:]
    private var debounces: [String: Task<Void, Never>] = [:]
    private var liveIds: Set<String> = []     // streams the hub has accepted and that are still up
    private var poller: Task<Void, Never>?
    private var isActive = false
    private var priority: [String] = []        // most important first (selected, then recent)

    let maxLiveStreams: Int
    let pollInterval: Duration

    init(mercure: MercureClient, client: MailTMClient, credentials: CredentialStore,
         sync: SyncEngine, writer: MailboxWriter, maxLiveStreams: Int = 12,
         pollInterval: Duration = .seconds(60),
         report: @escaping @Sendable (String, LiveStatus) async -> Void) {
        self.mercure = mercure
        self.client = client
        self.credentials = credentials
        self.sync = sync
        self.writer = writer
        self.maxLiveStreams = maxLiveStreams
        self.pollInterval = pollInterval
        self.report = report
    }

    // MARK: Lifecycle

    /// `accountIds` = non-archived addresses, ordered by importance.
    func start(accountIds: [String]) async {
        isActive = true
        priority = accountIds
        await rebalance()
        if poller == nil { poller = Task { await self.pollLoop() } }
        await sync.syncAll(accountIds)     // foreground catch-up
    }

    func stop() async {
        isActive = false
        poller?.cancel(); poller = nil
        debounces.values.forEach { $0.cancel() }
        debounces.removeAll()
        liveIds.removeAll()
        // Empty the table before suspending, so a concurrent start() is not undone.
        let open = streams
        streams.removeAll()
        open.values.forEach { $0.cancel() }
        for id in open.keys { await report(id, .offline) }
    }

    /// Call when the user opens an address so it gets a live slot.
    func prioritize(_ accountId: String) async {
        guard priority.contains(accountId) else { return }
        priority.removeAll { $0 == accountId }
        priority.insert(accountId, at: 0)
        await rebalance()
    }

    /// Replaces the set of live accounts after addresses are added, archived or deleted.
    /// Returns the ids that were not known before.
    @discardableResult
    func setAccounts(_ accountIds: [String]) async -> [String] {
        let wanted = Set(accountIds)
        let added = accountIds.filter { !priority.contains($0) }
        priority = added + priority.filter { wanted.contains($0) }
        for (id, task) in streams where !wanted.contains(id) {
            task.cancel()
            streams[id] = nil
            await report(id, .offline)
        }
        for id in Array(debounces.keys) where !wanted.contains(id) {
            debounces[id]?.cancel()
            debounces[id] = nil
        }
        await rebalance()
        return added
    }

    // MARK: Connection management

    private func rebalance() async {
        guard isActive else { return }
        let wanted = Set(priority.prefix(maxLiveStreams))
        for (id, task) in streams where !wanted.contains(id) {
            task.cancel()
            streams[id] = nil
            liveIds.remove(id)
            debounces[id]?.cancel()
            debounces[id] = nil
            await report(id, .polling)
        }
        guard isActive else { return }
        for id in wanted where streams[id] == nil {
            streams[id] = Task { await self.runStream(id) }
        }
    }

    private func markLive(_ accountId: String) async {
        guard streams[accountId] != nil else { return }
        liveIds.insert(accountId)
        await report(accountId, .live)
        sync.schedule(accountId)                    // catch up on anything missed
    }

    private func runStream(_ accountId: String) async {
        defer { liveIds.remove(accountId) }
        var attempt = 0
        var refreshedToken = false

        while !Task.isCancelled {
            guard let creds = await credentials.credentials(for: accountId) else {
                streams[accountId] = nil          // leave it to the poller
                return
            }
            await report(accountId, .connecting)
            let lastEventId = try? await writer.syncCursor(addressId: accountId).lastEventId
            let openedAt = ContinuousClock.now

            do {
                let stream = mercure.events(accountId: accountId, token: creds.token, lastEventId: lastEventId) {
                    Task { await self.markLive(accountId) }
                }

                for try await event in stream {
                    attempt = 0
                    refreshedToken = false
                    await handle(event, accountId: accountId)
                }
            } catch MercureError.unauthorized where !refreshedToken {
                refreshedToken = true
                _ = try? await credentials.refreshToken(for: accountId, using: client)
                continue
            } catch is CancellationError {
                return
            } catch {
                // fall through to backoff
            }

            liveIds.remove(accountId)
            if Task.isCancelled { return }
            // A connection that stayed up for a while is "healthy": restart backoff.
            if ContinuousClock.now - openedAt > .seconds(120) { attempt = 0 }
            let base = min(60, 1 << min(attempt, 6))
            let delay = Double(base) * Double.random(in: 0.8...1.2)
            attempt += 1
            await report(accountId, .backingOff(seconds: base))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func handle(_ event: SSEEvent, accountId: String) async {
        if let id = event.id { try? await writer.recordEventId(id, addressId: accountId) }

        // We don't trust the payload to contain the full message; it is a signal.
        // Decoding is only used to ignore obviously unrelated events.
        if let payload = try? JSONDecoder().decode(MercurePayload.self, from: Data(event.data.utf8)),
           payload.type == "Account", payload.id != accountId {
            return
        }

        // Debounce bursts (e.g. 10 newsletters at once) into one sync.
        debounces[accountId]?.cancel()
        debounces[accountId] = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self.sync.sync(accountId)
        }
    }

    // MARK: Polling fallback

    private func pollLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: pollInterval)
            guard isActive, !Task.isCancelled else { return }
            // Anything without a working stream: over the cap, connecting, or backing off.
            let notLive = priority.filter { !liveIds.contains($0) }
            await sync.syncAll(notLive)
        }
    }
}
