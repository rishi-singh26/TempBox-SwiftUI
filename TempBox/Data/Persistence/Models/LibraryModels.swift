//
//  LibraryModels.swift
//  TempBox — Core v6
//
//  The "library" store: user-owned, small, iCloud-synced data.
//  Folder and Address stay CloudKit-compatible (all properties defaulted,
//  all relationships optional, no #Unique).
//
//  Message data is NOT in this store any more. See MailboxModels.swift.
//

import Foundation
import SwiftData

/// Frozen: shipped schema. Changes go into a new version.
enum TempBoxSchemaV5: VersionedSchema {
    static var versionIdentifier = Schema.Version(5, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Folder.self, Address.self, Message.self, MessageBody.self, MailboxState.self]
    }

    // MARK: Folder

    @Model
    final class Folder {
        var id: String = ""
        var name: String = ""
        var color: String? = nil
        var isArchived: Bool = false
        var isDeleted: Bool = false
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now

        @Relationship(deleteRule: .nullify, inverse: \Address.folder)
        var addresses: [Address]? = []

        init(id: String = UUID().uuidString, name: String, color: String? = nil,
             isArchived: Bool = false, isDeleted: Bool = false,
             createdAt: Date = Date.now, updatedAt: Date = Date.now) {
            self.id = id
            self.name = name
            self.color = color
            self.isArchived = isArchived
            self.isDeleted = isDeleted
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    // MARK: Address

    @Model
    final class Address {
        /// mail.tm account id. Also the Mercure topic suffix: `/accounts/{id}`.
        var id: String = ""
        var name: String? = nil
        var address: String = ""
        var quota: Int = 0
        var used: Int = 0
        var isArchived: Bool = false
        var isDeleted: Bool = false
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now

        // Kept for backward compatibility with the V4.1 store and import/export.
        // New code reads credentials through CredentialStore (Keychain-first).
        var token: String?
        var password: String = ""

        @Relationship
        var folder: Folder?

        init(id: String, name: String?, address: String, quota: Int, used: Int,
             isArchived: Bool = false, isDeleted: Bool = false,
             createdAt: Date, updatedAt: Date, token: String?, password: String, folder: Folder? = nil) {
            self.id = id
            self.name = name
            self.address = address
            self.quota = quota
            self.used = used
            self.isArchived = isArchived
            self.isDeleted = isDeleted
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.token = token
            self.password = password
            self.folder = folder
        }
    }
}

enum TempBoxSchemaV6: VersionedSchema {
    static var versionIdentifier = Schema.Version(6, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Folder.self, Address.self,
         TempBoxSchemaV5.Message.self, TempBoxSchemaV5.MessageBody.self, TempBoxSchemaV5.MailboxState.self]
    }

    // MARK: Folder

    @Model
    final class Folder {
        var id: String = ""
        var name: String = ""
        var color: String? = nil
        var isArchived: Bool = false
        var isDeleted: Bool = false
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now

        @Relationship(deleteRule: .nullify, inverse: \Address.folder)
        var addresses: [Address]? = []

        init(id: String = UUID().uuidString, name: String, color: String? = nil,
             isArchived: Bool = false, isDeleted: Bool = false,
             createdAt: Date = Date.now, updatedAt: Date = Date.now) {
            self.id = id
            self.name = name
            self.color = color
            self.isArchived = isArchived
            self.isDeleted = isDeleted
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    // MARK: Address

    @Model
    final class Address {
        /// mail.tm account id. Also the Mercure topic suffix: `/accounts/{id}`.
        var id: String = ""
        var name: String? = nil
        var address: String = ""
        var quota: Int = 0
        var used: Int = 0
        var isArchived: Bool = false
        var isDeleted: Bool = false
        var createdAt: Date = Date.now
        var updatedAt: Date = Date.now

        // Kept for backward compatibility with the V4.1 store and import/export.
        // New code reads credentials through CredentialStore (Keychain-first).
        var token: String?
        var password: String = ""

        @Relationship
        var folder: Folder?

        /// Per-address opt-out; only matters while "Show Images in Emails" is on.
        var blocksRemoteImages: Bool = false

        init(id: String, name: String?, address: String, quota: Int, used: Int,
             isArchived: Bool = false, isDeleted: Bool = false,
             createdAt: Date, updatedAt: Date, token: String?, password: String, folder: Folder? = nil,
             blocksRemoteImages: Bool = false) {
            self.id = id
            self.name = name
            self.address = address
            self.quota = quota
            self.used = used
            self.isArchived = isArchived
            self.isDeleted = isDeleted
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.token = token
            self.password = password
            self.folder = folder
            self.blocksRemoteImages = blocksRemoteImages
        }

        var ifNameElseAddress: String {
            if let name, !name.isEmpty { return name }
            return address
        }

        var ifNameThenAddress: String {
            if let name, !name.isEmpty { return address }
            return ""
        }

        static func empty(id: String) -> Address {
            Address(id: id, name: "", address: "", quota: 0, used: 0,
                    createdAt: Date.now, updatedAt: Date.now, token: "", password: "")
        }
    }
}

typealias Folder = TempBoxSchemaV6.Folder
typealias Address = TempBoxSchemaV6.Address
