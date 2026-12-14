//
//  MercureClient.swift
//  TempBox — Core v5
//
//  Real-time events from mail.tm are Server-Sent Events published by a Mercure hub:
//
//    GET https://mercure.mail.tm/.well-known/mercure?topic=/accounts/{accountId}
//    Authorization: Bearer <account token>
//    Accept: text/event-stream
//    Last-Event-ID: <id>          (optional, on reconnect)
//
//  Each event's `data:` is JSON. The documented event is the Account resource with an
//  updated `used` value when mail arrives. Some deployments also publish Message
//  resources (`"@type": "Message"`); both are handled.
//
//  NOTE: `URLSession.AsyncBytes.lines` drops empty lines, and an empty line is the SSE
//  event terminator, so this parses the byte stream directly.
//

import Foundation

struct SSEEvent: Sendable {
    var id: String?
    var event: String?
    var data: String
    var retry: Int?
}

enum MercureError: Error, Sendable { case unauthorized, http(Int) }

struct MercureClient: Sendable {
    static let hub = URL(string: "https://mercure.mail.tm/.well-known/mercure")!

    let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60 * 60     // idle time between bytes
        config.timeoutIntervalForResource = 60 * 60 * 24
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    /// For tests.
    init(session: URLSession) {
        self.session = session
    }

    /// A finite stream: it ends (or throws) when the connection drops.
    /// Reconnection policy lives in RealtimeCoordinator, not here.
    /// `onOpen` is called once the hub has accepted the connection.
    func events(accountId: String, token: String, lastEventId: String?,
                onOpen: (@Sendable () -> Void)? = nil) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var comps = URLComponents(url: Self.hub, resolvingAgainstBaseURL: false)!
                    comps.queryItems = [URLQueryItem(name: "topic", value: "/accounts/\(accountId)")]
                    var req = URLRequest(url: comps.url!)
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                    if let lastEventId { req.setValue(lastEventId, forHTTPHeaderField: "Last-Event-ID") }

                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        throw http.statusCode == 401 ? MercureError.unauthorized : MercureError.http(http.statusCode)
                    }

                    onOpen?()
                    var parser = SSEParser()
                    for try await byte in bytes {
                        if let event = parser.consume(byte) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Byte-level SSE parser (WHATWG EventSource rules, minus BOM handling).
struct SSEParser {
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var id: String?
    private var event: String?
    private var data: [String] = []
    private var retry: Int?

    mutating func consume(_ byte: UInt8) -> SSEEvent? {
        switch byte {
        case 0x0A where lastWasCR:          // \r\n: already handled at \r
            lastWasCR = false
            return nil
        case 0x0A, 0x0D:
            lastWasCR = (byte == 0x0D)
            return endOfLine()
        default:
            lastWasCR = false
            line.append(byte)
            return nil
        }
    }

    private mutating func endOfLine() -> SSEEvent? {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { return dispatch() }
        let text = String(decoding: line, as: UTF8.self)
        if text.hasPrefix(":") { return nil }                // comment / heartbeat
        let field: Substring
        var value: Substring = ""
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(text)
        }
        switch field {
        case "data":  data.append(String(value))
        case "event": event = String(value)
        case "id":    id = String(value)
        case "retry": retry = Int(value)
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> SSEEvent? {
        defer { data.removeAll(); event = nil; retry = nil }   // `id` persists per spec
        guard !data.isEmpty else { return nil }
        return SSEEvent(id: id, event: event, data: data.joined(separator: "\n"), retry: retry)
    }
}

/// What we care about inside an event's JSON.
struct MercurePayload: Decodable, Sendable {
    var type: String?
    var id: String
    var used: Int?
    var quota: Int?
    var accountId: String?

    enum CodingKeys: String, CodingKey {
        case type = "@type", id, used, quota, accountId
    }
}
