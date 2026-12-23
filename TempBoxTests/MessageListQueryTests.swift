//
//  MessageListQueryTests.swift
//  TempBoxTests
//

import XCTest
import SwiftData
@testable import TempBox

@MainActor
final class MessageListQueryTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        container = try makeTestModelContainer()
    }

    /// `age` in seconds: a larger age is older.
    @discardableResult
    private func add(_ id: String, address: String = "a", age: TimeInterval, subject: String = "") -> Message {
        let message = Message(remoteId: id, addressId: address)
        message.receivedAt = base.addingTimeInterval(-age)
        message.subject = subject
        message.searchKey = SearchKey.fold(subject)
        context.insert(message)
        return message
    }

    private func neighbor(_ message: Message, _ direction: MessageListQuery.Direction,
                          ids: [String] = ["a"], search: String = "") throws -> String? {
        try context.fetch(MessageListQuery.neighbor(of: message, direction: direction,
                                                    accountIds: ids, search: search)).first?.remoteId
    }

    private func list(ids: [String] = ["a"], search: String = "") throws -> [String] {
        try context.fetch(MessageListQuery.descriptor(accountIds: ids, search: search)).map(\.remoteId)
    }

    func testNeighbors_followListOrder() throws {
        let newest = add("m1", age: 10)
        let middle = add("m2", age: 20)
        let oldest = add("m3", age: 30)
        XCTAssertEqual(try list(), ["m1", "m2", "m3"])
        XCTAssertEqual(try neighbor(middle, .previous), "m1")
        XCTAssertEqual(try neighbor(middle, .next), "m3")
        XCTAssertNil(try neighbor(newest, .previous))
        XCTAssertEqual(try neighbor(newest, .next), "m2")
        XCTAssertNil(try neighbor(oldest, .next))
    }

    func testNeighbors_equalTimestampsAreNeitherSkippedNorRepeated() throws {
        add("c", age: 10)
        add("a", age: 10)
        add("b", age: 10)
        add("z", age: 20)
        let order = try list()
        XCTAssertEqual(order, ["a", "b", "c", "z"])
        let byId = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Message>()).map { ($0.remoteId, $0) })
        var walked = [order[0]]
        while let next = try neighbor(byId[walked.last!]!, .next) { walked.append(next) }
        XCTAssertEqual(walked, order)
        var back = [order[3]]
        while let previous = try neighbor(byId[back.last!]!, .previous) { back.append(previous) }
        XCTAssertEqual(back, order.reversed())
    }

    func testNeighbors_singleMessageHasNone() throws {
        let only = add("m1", age: 1)
        XCTAssertNil(try neighbor(only, .previous))
        XCTAssertNil(try neighbor(only, .next))
    }

    func testNeighbors_stayInTheGivenAddresses() throws {
        add("m1", address: "a", age: 10)
        let middle = add("m2", address: "a", age: 20)
        add("x", address: "b", age: 15)
        XCTAssertEqual(try neighbor(middle, .previous), "m1")
        XCTAssertEqual(try neighbor(middle, .previous, ids: ["a", "b"]), "x")
    }

    func testNeighbors_respectSearch() throws {
        add("m1", age: 10, subject: "Invoice")
        let middle = add("m2", age: 20, subject: "Invoice again")
        add("m3", age: 30, subject: "Hello")
        add("m4", age: 40, subject: "Invoice")
        XCTAssertEqual(try list(search: "invoice"), ["m1", "m2", "m4"])
        XCTAssertEqual(try neighbor(middle, .next, search: " Invoice "), "m4")
        XCTAssertEqual(try neighbor(middle, .next), "m3")
    }

    func testQuickTaps_eachStepStartsFromTheNewSelection() throws {
        add("m1", age: 10)
        let second = add("m2", age: 20)
        add("m3", age: 30)
        add("m4", age: 40)
        var selected = second
        for _ in 0..<2 {
            let id = try XCTUnwrap(try neighbor(selected, .next))
            selected = try XCTUnwrap(context.fetch(FetchDescriptor<Message>()).first { $0.remoteId == id })
        }
        XCTAssertEqual(selected.remoteId, "m4")
    }

    // MARK: - realistic ids and edge cases

    /// Walks the whole list with `neighborMessage` in both directions and compares it with the list.
    private func assertWalkMatchesList(ids: [String] = ["a"], search: String = "",
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        let order = try context.fetch(MessageListQuery.descriptor(accountIds: ids, search: search))
        XCTAssertFalse(order.isEmpty, file: file, line: line)
        var forward = [order[0]]
        while let next = MessageListQuery.neighborMessage(of: forward.last!, direction: .next,
                                                          accountIds: ids, search: search, in: context) {
            forward.append(next)
            if forward.count > order.count { break }
        }
        XCTAssertEqual(forward.map(\.remoteId), order.map(\.remoteId), file: file, line: line)
        var backward = [order[order.count - 1]]
        while let previous = MessageListQuery.neighborMessage(of: backward.last!, direction: .previous,
                                                              accountIds: ids, search: search, in: context) {
            backward.append(previous)
            if backward.count > order.count { break }
        }
        XCTAssertEqual(backward.map(\.remoteId), order.reversed().map(\.remoteId), file: file, line: line)
    }

    func testNeighbors_tiesWithRealisticIds() throws {
        // mail.tm ids are hex with digits and letters; mix lengths, digits and case.
        for id in ["5f9b", "5f12b", "5F9a", "a9b", "a12b", "A1", "a1", "0", "10", "9"] {
            add(id, age: 10)
        }
        add("later", age: 5)
        add("earlier", age: 50)
        try assertWalkMatchesList()
    }

    func testNeighbors_tiesAtDistantPast() throws {
        for id in ["a9", "a12", "b1", "a100"] {
            let message = Message(remoteId: id, addressId: "a")
            message.searchKey = ""
            context.insert(message)   // receivedAt stays .distantPast
        }
        try assertWalkMatchesList()
    }

    func testNeighbors_unifiedScopeWalksAllAddressesInOrder() throws {
        add("m1", address: "a", age: 10)
        add("m2", address: "b", age: 20)
        add("m3", address: "a", age: 30)
        add("m4", address: "b", age: 30)
        try assertWalkMatchesList(ids: ["a", "b"])
        try assertWalkMatchesList(ids: ["a"])
        try assertWalkMatchesList(ids: ["b"])
    }

    func testNeighbors_withSearchWalkMatchesFilteredList() throws {
        for (index, subject) in ["Invoice", "Hello", "invoice 2", "Invoice", "Other"].enumerated() {
            add("id\(index)", age: TimeInterval(10 * index), subject: subject)
        }
        try assertWalkMatchesList(search: "invoice")
    }

    func testNeighbors_openMessageOutsideTheSearchStillHasNeighbors() throws {
        add("m1", age: 10, subject: "Invoice")
        let open = add("m2", age: 20, subject: "Hello")
        add("m3", age: 30, subject: "Invoice")
        XCTAssertEqual(try neighbor(open, .previous, search: "invoice"), "m1")
        XCTAssertEqual(try neighbor(open, .next, search: "invoice"), "m3")
    }

    func testNeighbors_emptyAccountListFindsNothing() throws {
        let message = add("m1", age: 10)
        add("m2", age: 20)
        XCTAssertNil(try neighbor(message, .next, ids: []))
    }

    func testDescriptor_filtersByAccountsAndSearch() throws {
        add("m1", address: "a", age: 10, subject: "Invoice")
        add("m2", address: "b", age: 20, subject: "Invoice")
        add("m3", address: "c", age: 30, subject: "Invoice")
        add("m4", address: "a", age: 40, subject: "Hello")
        XCTAssertEqual(try list(ids: ["a"]), ["m1", "m4"])
        XCTAssertEqual(try list(ids: ["a", "b"]), ["m1", "m2", "m4"])
        XCTAssertEqual(try list(ids: ["a", "b"], search: "INVOICE"), ["m1", "m2"])
        XCTAssertEqual(try list(ids: []), [])
    }

    func testNeighborMessage_returnsNilAtEnds() throws {
        let first = add("m1", age: 10)
        let last = add("m2", age: 20)
        XCTAssertNil(MessageListQuery.neighborMessage(of: first, direction: .previous, accountIds: ["a"],
                                                      search: "", in: context))
        XCTAssertNil(MessageListQuery.neighborMessage(of: last, direction: .next, accountIds: ["a"],
                                                      search: "", in: context))
    }
}
