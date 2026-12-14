//
//  MercureClientTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

final class MercureClientTests: XCTestCase {

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    private func sut(status: Int, body: String = "") -> MercureClient {
        MockURLProtocol.requestHandler = { request in
            (MockURLProtocol.response(statusCode: status, url: request.url!), Data(body.utf8))
        }
        return MercureClient(session: MockURLProtocol.makeSession())
    }

    private func drain(_ stream: AsyncThrowingStream<SSEEvent, Error>) async throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    func testOnOpen_calledOnceAfterTheHubAcceptsTheConnection() async throws {
        let opened = Counter()
        let client = sut(status: 200, body: "id: 1\ndata: {}\n\n")
        let events = try await drain(client.events(accountId: "acct", token: "t", lastEventId: nil) { opened.increment() })
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(events.map(\.id), ["1"])
    }

    func testOnOpen_notCalledWhenUnauthorized() async {
        let opened = Counter()
        let client = sut(status: 401)
        do {
            _ = try await drain(client.events(accountId: "acct", token: "t", lastEventId: nil) { opened.increment() })
            XCTFail("Expected an error")
        } catch {
            guard case MercureError.unauthorized = error else { return XCTFail("Wrong error: \(error)") }
        }
        XCTAssertEqual(opened.count, 0)
    }

    func testOnOpen_notCalledOnServerError() async {
        let opened = Counter()
        let client = sut(status: 503)
        do {
            _ = try await drain(client.events(accountId: "acct", token: "t", lastEventId: nil) { opened.increment() })
            XCTFail("Expected an error")
        } catch {
            guard case MercureError.http(503) = error else { return XCTFail("Wrong error: \(error)") }
        }
        XCTAssertEqual(opened.count, 0)
    }

    func testEvents_withoutOnOpen_stillWork() async throws {
        let client = sut(status: 200, body: "data: hello\n\n")
        let events = try await drain(client.events(accountId: "acct", token: "t", lastEventId: nil))
        XCTAssertEqual(events.map(\.data), ["hello"])
    }

    func testRequest_carriesTopicTokenAndLastEventId() async throws {
        var captured: URLRequest?
        MockURLProtocol.requestHandler = { request in
            captured = request
            return (MockURLProtocol.response(statusCode: 200, url: request.url!), Data())
        }
        let client = MercureClient(session: MockURLProtocol.makeSession())
        _ = try await drain(client.events(accountId: "acct-9", token: "secret", lastEventId: "42"))
        let request = try XCTUnwrap(captured)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Last-Event-ID"), "42")
        XCTAssertTrue(request.url?.absoluteString.contains("topic=/accounts/acct-9") ?? false)
    }
}
