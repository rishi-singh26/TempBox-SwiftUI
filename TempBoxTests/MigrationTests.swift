//
//  MigrationTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

final class MigrationTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Writes a store the way the V4.1 app did.
    private func seedOldStore() throws {
        let schema = Schema([AddressSchemaV41.Address.self, AddressSchemaV41.Folder.self])
        let container = try ModelContainer(
            for: schema, migrationPlan: AddressMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, url: directory.appending(path: "default.store"),
                                                cloudKitDatabase: .none)])
        let context = ModelContext(container)
        let folder = AddressSchemaV41.Folder(id: "f1", name: "Work")
        context.insert(folder)
        let address = AddressSchemaV41.Address(id: "a1", name: "N", address: "a1@test.io", quota: 1, used: 0,
                                               createdAt: .now, updatedAt: .now, token: "t", password: "p")
        context.insert(address)
        address.folder = folder
        for i in 1...2 {
            let message = AddressSchemaV41.Message(
                remoteId: "m\(i)", accountId: "a1", msgid: "x", fromName: "Bob", fromAddress: "bob@test.io",
                to: "Me::a1@test.io:::::b@test.io", subject: "Héllo \(i)", html: ["<p>\(i)</p>"],
                seen: i == 1, isDeleted: false, hasAttachments: false, size: 1,
                downloadUrl: "/dl", sourceUrl: "/s",
                createdAt: "2026-04-0\(i)T10:00:00+00:00", updatedAt: "2026-04-0\(i)T10:00:00+00:00")
            context.insert(message)
            message.address = address
        }
        try context.save()
    }

    /// Writes both stores the way the V5 app did.
    private func seedV5Store() throws {
        let schema = Schema(versionedSchema: TempBoxSchemaV5.self)
        let library = ModelConfiguration(
            "Library", schema: Schema([TempBoxSchemaV5.Folder.self, TempBoxSchemaV5.Address.self]),
            url: directory.appending(path: "default.store"), cloudKitDatabase: .none)
        let mailbox = ModelConfiguration(
            "Mailbox", schema: Schema([Message.self, MessageBody.self, MailboxState.self]),
            url: directory.appending(path: "mailbox.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [library, mailbox])
        let context = ModelContext(container)
        let folder = TempBoxSchemaV5.Folder(id: "f1", name: "Work")
        context.insert(folder)
        let address = TempBoxSchemaV5.Address(id: "a1", name: "N", address: "a1@test.io", quota: 1, used: 0,
                                              createdAt: .now, updatedAt: .now, token: "t", password: "p")
        context.insert(address)
        address.folder = folder
        context.insert(Message(remoteId: "m1", addressId: "a1"))
        try context.save()
    }

    func testMigratingFromV5_keepsDataAndShowsImagesByDefault() throws {
        try seedV5Store()

        let container = try PersistenceController.makeContainer(directory: directory, cloudKit: .none)

        let context = ModelContext(container)
        let address = try XCTUnwrap(context.fetch(FetchDescriptor<Address>()).first)
        XCTAssertEqual(address.folder?.name, "Work")
        XCTAssertEqual(address.password, "p")
        XCTAssertFalse(address.blocksRemoteImages)
        // The mailbox store must not have been deleted by the recovery path.
        XCTAssertEqual(try context.fetch(FetchDescriptor<Message>()).map(\.remoteId), ["m1"])
    }

    func testMigratingFromV41_keepsAddressesFoldersAndMessages() async throws {
        try seedOldStore()

        let container = try PersistenceController.makeContainer(directory: directory, cloudKit: .none)
        try await LegacyMessageImporter(modelContainer: container).importIfNeeded()

        let context = ModelContext(container)
        let address = try XCTUnwrap(context.fetch(FetchDescriptor<Address>()).first)
        XCTAssertEqual(address.folder?.name, "Work")
        XCTAssertEqual(address.password, "p")

        let messages = try context.fetch(FetchDescriptor<Message>(sortBy: [SortDescriptor(\.remoteId)]))
        XCTAssertEqual(messages.map(\.remoteId), ["m1", "m2"])
        XCTAssertEqual(messages[0].body?.htmlString, "<p>1</p>")
        XCTAssertEqual(messages[0].body?.to.map(\.address), ["a1@test.io", "b@test.io"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<MailboxState>()).first?.unreadCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.appending(path: "legacy-messages.json").path))
    }
}
