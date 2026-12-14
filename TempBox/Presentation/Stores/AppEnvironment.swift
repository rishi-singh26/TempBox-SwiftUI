//
//  AppEnvironment.swift
//  TempBox
//
//  Composition root for the data layer. Builds every service exactly once.
//
//   Views ── @Query ── mainContext  ◀── MailboxWriter (background context)
//   MailActions (optimistic UI)     ──▶ SyncEngine ── MailTMClient ── mail.tm
//   StatusStore (observable)        ◀── RealtimeCoordinator ── Mercure
//

import Foundation
import SwiftData
import SwiftUI

@MainActor
@Observable
final class StatusStore {
    var sync: [String: SyncPhase] = [:]
    var live: [String: LiveStatus] = [:]
}

@MainActor
final class AppEnvironment {
    let container: ModelContainer
    let credentials: CredentialStore
    let client: MailTMClient
    let writer: MailboxWriter
    let sync: SyncEngine
    let realtime: RealtimeCoordinator
    let status: StatusStore
    let actions: MailActions

    private var isActive = false

    init(container: ModelContainer, session: URLSession = .shared) {
        self.container = container
        let status = StatusStore()
        self.status = status

        // Token refresh writes the new token back to the Address row (library store).
        let credentials = CredentialStore { accountId, token in
            await MainActor.run {
                let context = container.mainContext
                var descriptor = FetchDescriptor<Address>(predicate: #Predicate { $0.id == accountId })
                descriptor.fetchLimit = 1
                if let address = try? context.fetch(descriptor).first {
                    address.token = token
                    try? context.save()
                }
            }
        }
        self.credentials = credentials

        let client = MailTMClient(session: session, limiter: RateLimiter(), credentials: credentials)
        self.client = client

        let writer = MailboxWriter(modelContainer: container)
        self.writer = writer

        let sync = SyncEngine(
            client: client, writer: writer,
            report: { id, phase in await MainActor.run { status.sync[id] = phase } }
        )
        self.sync = sync

        self.realtime = RealtimeCoordinator(
            mercure: MercureClient(), client: client, credentials: credentials,
            sync: sync, writer: writer,
            report: { id, state in await MainActor.run { status.live[id] = state } }
        )

        self.actions = MailActions(client: client, writer: writer, sync: sync)
    }

    /// Call once at launch, before real-time starts.
    func bootstrap() async {
        let container = container
        do {
            // Detached so the importer's context is not tied to the main queue.
            try await Task.detached {
                try await LegacyMessageImporter(modelContainer: container).importIfNeeded()
            }.value
        } catch {
            print("AppEnvironment: legacy message import failed: \(error)")
        }
        await credentials.load(loadCredentials())
    }

    /// Non-archived account ids, ordered for live-stream priority.
    func liveAccountIds() -> [String] {
        let descriptor = FetchDescriptor<Address>(
            predicate: #Predicate { !$0.isArchived && !$0.isDeleted },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? container.mainContext.fetch(descriptor)) ?? []).map(\.id)
    }

    // MARK: Real-time lifecycle

    func startRealtime() async {
        isActive = true
        await credentials.load(loadCredentials())
        await realtime.start(accountIds: liveAccountIds())
    }

    func stopRealtime() async {
        isActive = false
        await realtime.stop()
    }

    /// Call whenever the set of active addresses changes, whether the change was
    /// made here or arrived through iCloud.
    func reconcile() async {
        await credentials.load(loadCredentials())
        let added = await realtime.setAccounts(liveAccountIds())
        guard isActive else { return }
        await sync.syncAll(added)
    }

    private func loadCredentials() -> [AccountCredentials] {
        let all = (try? container.mainContext.fetch(FetchDescriptor<Address>())) ?? []
        return all.compactMap { address in
            // An empty token is fine: the first 401 fetches a new one.
            let token = address.token ?? ""
            guard !token.isEmpty || !address.password.isEmpty else { return nil }
            return AccountCredentials(accountId: address.id, address: address.address,
                                      password: address.password, token: token)
        }
    }
}
