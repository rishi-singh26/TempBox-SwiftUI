//
//  TestModelContainer.swift
//  TempBoxTests
//

import Foundation
import SwiftData
@testable import TempBox

/// A fresh in-memory container with both stores. No data leaks between tests.
@MainActor
func makeTestModelContainer() throws -> ModelContainer {
    try PersistenceController.makeContainer(inMemory: true)
}

/// Creates an Address suitable for insertion into a test container.
func makeAddress(
    id: String = "addr-1",
    address: String? = nil,
    name: String? = nil,
    isDeleted: Bool = false,
    isArchived: Bool = false,
    token: String = "tok-test",
    createdAt: Date = Date()
) -> Address {
    Address(
        id: id,
        name: name,
        address: address ?? "\(id)@test.io",
        quota: 40_000_000,
        used: 0,
        isArchived: isArchived,
        isDeleted: isDeleted,
        createdAt: createdAt,
        updatedAt: createdAt,
        token: token,
        password: "pass123"
    )
}

/// Waits for work started in an unstructured Task.
@MainActor
func waitUntil(timeout: TimeInterval = 5, _ condition: () async -> Bool) async -> Bool {
    let end = Date.now.addingTimeInterval(timeout)
    while Date.now < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return false
}
