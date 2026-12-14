//
//  MailActions.swift
//  TempBox — Core v5
//
//  User-initiated mutations. Optimistic: the local store changes first (UI updates
//  instantly through @Query), then the server call runs; on failure the change is
//  rolled back. A 404 means the server copy is already gone, so the local change stands.
//

import Foundation

@MainActor
final class MailActions {
    private let client: MailTMClient
    private let writer: MailboxWriter
    private let sync: SyncEngine

    init(client: MailTMClient, writer: MailboxWriter, sync: SyncEngine) {
        self.client = client
        self.writer = writer
        self.sync = sync
    }

    func setSeen(_ seen: Bool, remoteId: String, accountId: String, removedFromRemote: Bool) async {
        guard let previous = try? await writer.setSeen(remoteId: remoteId, seen: seen), previous != seen else { return }
        guard !removedFromRemote else { return }
        do {
            try await client.setSeen(seen, messageId: remoteId, accountId: accountId)
        } catch MailTMError.notFound {
            // keep local state
        } catch {
            _ = try? await writer.setSeen(remoteId: remoteId, seen: previous)
        }
    }

    func delete(remoteId: String, accountId: String, removedFromRemote: Bool) async {
        guard let snapshot = try? await writer.delete(remoteId: remoteId) else { return }
        guard !removedFromRemote else { return }
        do {
            try await client.deleteMessage(id: remoteId, accountId: accountId)
        } catch MailTMError.notFound {
            // already gone
        } catch {
            _ = try? await writer.upsertHeaders([snapshot], addressId: accountId)   // restore row
        }
    }

    func refresh(accountIds: [String]) async {
        await sync.syncAll(accountIds)
    }
}
