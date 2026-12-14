//
//  MailDate.swift
//  TempBox — Core v5
//
//  ONE place that parses and formats dates. The old code built a new
//  ISO8601DateFormatter on every call (including inside sort comparators and
//  every row render), which is one of the main causes of the slow list.
//
//  Date.ISO8601FormatStyle is a Sendable value type, so it can be shared across
//  actors without locks.
//

import Foundation

enum MailDate {
    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plain = Date.ISO8601FormatStyle()

    /// Parses "2026-04-05T15:50:36+00:00" and "2026-04-05T15:50:36.123Z".
    static func parse(_ string: String) -> Date? {
        if let d = try? plain.parse(string) { return d }
        return try? withFraction.parse(string)
    }

    /// Row label: "14:05", "Yesterday", "Mon", "12 Mar", "12 Mar 2024".
    static func rowLabel(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// JSONDecoder date strategy for mail.tm payloads.
extension JSONDecoder.DateDecodingStrategy {
    static let mailTM = custom { decoder in
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let date = MailDate.parse(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Bad date: \(s)")
        }
        return date
    }
}
