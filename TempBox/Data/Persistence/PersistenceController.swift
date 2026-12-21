//
//  PersistenceController.swift
//  TempBox — Core v5
//
//  One ModelContainer, two stores:
//   • "Library"  – Folder, Address            – CloudKit private DB
//   • "Mailbox"  – Message, MessageBody, MailboxState – local only, rebuildable
//
//  The main context (container.mainContext) is used ONLY for reads (@Query) and
//  tiny user edits (rename, move to folder). All network-driven writes go through
//  `MailboxWriter`, a @ModelActor with its own background context. SwiftData merges
//  background saves into the main context automatically, and @Query re-renders.
//

import Foundation
import SwiftData

enum PersistenceController {

    /// `directory` and `cloudKit` exist so tests can migrate a throwaway store.
    static func makeContainer(
        inMemory: Bool = false,
        directory: URL = .applicationSupportDirectory,
        cloudKit: ModelConfiguration.CloudKitDatabase = .automatic
    ) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TempBoxSchemaV6.self)
        let librarySchema = Schema([Folder.self, Address.self])
        let mailboxSchema = Schema([Message.self, MessageBody.self, MailboxState.self])

        // IMPORTANT: the library store keeps the SAME file the app uses today
        // (SwiftData's default "default.store"), so the V4.1 -> V5 migration runs
        // in place and CloudKit does not see a brand-new store.
        let library: ModelConfiguration
        let mailbox: ModelConfiguration
        if inMemory {
            library = ModelConfiguration("Library", schema: librarySchema,
                                         isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            mailbox = ModelConfiguration("Mailbox", schema: mailboxSchema,
                                         isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            library = ModelConfiguration("Library", schema: librarySchema,
                                         url: directory.appending(path: "default.store"),
                                         cloudKitDatabase: cloudKit)
            mailbox = ModelConfiguration("Mailbox", schema: mailboxSchema,
                                         url: directory.appending(path: "mailbox.store"),
                                         cloudKitDatabase: .none)
        }

        do {
            return try ModelContainer(
                for: schema,
                migrationPlan: TempBoxMigrationPlan.self,
                configurations: [library, mailbox]
            )
        } catch {
            // The mailbox store is a cache. If ONLY it is corrupt/incompatible,
            // delete it and retry instead of crashing the app.
            if !inMemory, MailboxStoreRecovery.deleteMailboxStore(url: mailbox.url) {
                return try ModelContainer(
                    for: schema,
                    migrationPlan: TempBoxMigrationPlan.self,
                    configurations: [library, mailbox]
                )
            }
            throw error
        }
    }
}

enum MailboxStoreRecovery {
    /// Deletes the SQLite file plus its -wal / -shm siblings.
    static func deleteMailboxStore(url: URL) -> Bool {
        let fm = FileManager.default
        var deleted = false
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: file.path) {
                try? fm.removeItem(at: file)
                deleted = true
            }
        }
        return deleted
    }
}
