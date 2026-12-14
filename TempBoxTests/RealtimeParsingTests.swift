//
//  RealtimeParsingTests.swift
//  TempBoxTests
//

import XCTest
@testable import TempBox

final class SSEParserTests: XCTestCase {

    private func parse(_ text: String) -> [SSEEvent] {
        var parser = SSEParser()
        return text.utf8.compactMap { parser.consume($0) }
    }

    func testMultiLineDataWithCRLF() {
        let events = parse("data: a\r\ndata: b\r\n\r\n")
        XCTAssertEqual(events.map(\.data), ["a\nb"])
    }

    func testCommentsAndEmptyBlocksProduceNoEvent() {
        XCTAssertTrue(parse(": heartbeat\n\n\n").isEmpty)
    }

    func testIdCarriesOverToLaterEvents() {
        let events = parse("id: 7\nevent: update\ndata: x\n\ndata: y\n\n")
        XCTAssertEqual(events.map(\.id), ["7", "7"])
        XCTAssertEqual(events.map(\.event), ["update", nil])
    }
}

final class MailDateTests: XCTestCase {
    func testParsesBothServerForms() {
        XCTAssertNotNil(MailDate.parse("2026-04-05T15:50:36+00:00"))
        XCTAssertNotNil(MailDate.parse("2026-04-05T15:50:36.123Z"))
        XCTAssertNil(MailDate.parse("yesterday"))
    }
}
