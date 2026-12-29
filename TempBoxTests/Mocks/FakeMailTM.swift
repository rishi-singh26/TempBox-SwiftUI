//
//  FakeMailTM.swift
//  TempBoxTests
//
//  A small in-memory mail.tm, served through MockURLProtocol.
//

import Foundation
@testable import TempBox

final class FakeMailTM: @unchecked Sendable {
    private let lock = NSLock()

    /// Newest first.
    private var _messageIds: [String] = []
    private var _log: [String] = []
    private var _statusOverride: ((String, URLRequest) -> Int?)?
    private var _delay: TimeInterval = 0
    private var _token = "tok"
    private var _hasDomains = true

    var messageIds: [String] {
        get { lock.withLock { _messageIds } }
        set { lock.withLock { _messageIds = newValue } }
    }
    /// "METHOD /path?query" for every request received.
    var log: [String] { lock.withLock { _log } }
    /// Return a status code to fail a request. Receives the log line.
    var statusOverride: ((String, URLRequest) -> Int?)? {
        get { lock.withLock { _statusOverride } }
        set { lock.withLock { _statusOverride = newValue } }
    }
    var delay: TimeInterval {
        get { lock.withLock { _delay } }
        set { lock.withLock { _delay = newValue } }
    }
    /// False makes GET /domains return an empty list.
    var hasDomains: Bool {
        get { lock.withLock { _hasDomains } }
        set { lock.withLock { _hasDomains = newValue } }
    }
    var token: String {
        get { lock.withLock { _token } }
        set { lock.withLock { _token = newValue } }
    }

    func count(_ prefix: String) -> Int { log.filter { $0.hasPrefix(prefix) }.count }
    func clearLog() { lock.withLock { _log = [] } }

    func makeSession() -> URLSession {
        MockURLProtocol.requestHandler = { [self] request in try handle(request) }
        return MockURLProtocol.makeSession()
    }

    private func handle(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let url = request.url!
        let line = "\(request.httpMethod ?? "GET") \(url.path)\(url.query.map { "?\($0)" } ?? "")"
        lock.withLock { _log.append(line) }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        if let status = statusOverride?(line, request) {
            return (MockURLProtocol.response(statusCode: status, url: url), Data())
        }
        let parts = url.path.split(separator: "/").map(String.init)
        var body: Any = [String: Any]()
        var status = 200
        switch (request.httpMethod ?? "GET", parts.first, parts.count) {
        case ("GET", "messages", 1):
            let page = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "page" }?.value ?? "1") ?? 1
            let ids = messageIds
            let slice = ids.dropFirst((page - 1) * MailTMClient.pageSize).prefix(MailTMClient.pageSize)
            body = ["hydra:member": slice.map { Self.summary($0) }, "hydra:totalItems": ids.count]
        case ("GET", "messages", 2):
            body = Self.detail(parts[1])
        case ("POST", "token", 1):
            body = ["id": "acct", "token": token]
        case ("GET", "accounts", 2), ("POST", "accounts", 1):
            body = Self.account("acct")
        case ("GET", "domains", 1):
            let domains: [[String: Any]] = hasDomains
                ? [["id": "d1", "domain": "test.io", "isActive": true, "isPrivate": false]] : []
            body = ["hydra:member": domains, "hydra:totalItems": domains.count]
        default:
            status = 204
        }
        let data = status == 204 ? Data() : try JSONSerialization.data(withJSONObject: body)
        return (MockURLProtocol.response(statusCode: status, url: url), data)
    }

    static func account(_ id: String) -> [String: Any] {
        ["id": id, "address": "\(id)@test.io", "quota": 40_000_000, "used": 7,
         "createdAt": "2024-01-01T00:00:00+00:00", "updatedAt": "2024-01-02T00:00:00+00:00"]
    }

    static func summary(_ id: String, subject: String = "Subject", seen: Bool = false) -> [String: Any] {
        ["id": id, "accountId": "acct", "from": ["name": "Sender", "address": "from@test.io"],
         "subject": subject, "intro": "Intro", "seen": seen, "hasAttachments": false, "size": 1,
         "createdAt": "2024-01-15T10:00:00+00:00", "updatedAt": "2024-01-15T10:00:00+00:00"]
    }

    static func detail(_ id: String) -> [String: Any] {
        var json = summary(id)
        json["to"] = [["name": "", "address": "acct@test.io"]]
        json["cc"] = [["name": "C", "address": "c@test.io"]]
        json["bcc"] = [["name": "", "address": "b@test.io"]]
        json["html"] = ["<p>one</p>", "<p>two</p>"]
        json["text"] = "one two"
        json["downloadUrl"] = "/messages/\(id)/download"
        return json
    }

    /// Decodes the JSON above into the DTOs the app uses.
    static func decode<T: Decodable>(_ json: Any) -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .mailTM
        return try! decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
