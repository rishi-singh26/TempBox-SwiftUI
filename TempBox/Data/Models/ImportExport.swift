//
//  ImportExport.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import Foundation

enum ExportError: Error {
    case objectToDataConversionFailed
    case encodingFailed(underlying: Error)
    
    var errorDescription: String? {
        switch self {
        case .objectToDataConversionFailed:
            return "Failed to convert export object to data."
        case .encodingFailed(let underlying):
            return "Failed to encode object to JSON. Reason: \(underlying.localizedDescription)"
        }
    }
}

struct VersionContainer: Codable {
    let version: String
}

/// Decodes one array element without failing the whole array when that element is malformed.
private struct LossyElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Keeps the first entry for every id and email (case-insensitive) and drops the rest.
/// Returns the kept entries and how many entries were dropped from `total` (invalid, malformed or duplicated).
private func keepUnique<T>(_ items: [T], total: Int, id: (T) -> String, email: (T) -> String) -> ([T], skipped: Int) {
    var seenIds = Set<String>()
    var seenEmails = Set<String>()
    var kept: [T] = []
    for item in items {
        let itemId = id(item)
        let itemEmail = email(item).lowercased()
        guard !seenIds.contains(itemId), !seenEmails.contains(itemEmail) else { continue }
        seenIds.insert(itemId)
        seenEmails.insert(itemEmail)
        kept.append(item)
    }
    return (kept, total - kept.count)
}

private func looksLikeEmail(_ value: String) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && trimmed.contains("@") && !trimmed.contains(" ")
}

// MARK: - Export Version Two models
struct ExportVersionTwo: Codable, JSONEncodable {
    let version: String = "2.0.0"
    static let staticVersion: String = "2.0.0"
    let exportDate: String
    let addresses: [ExportVersionTwoAddress]
    /// Entries in the file that were malformed, invalid or duplicated and therefore left out of `addresses`.
    let skippedCount: Int

    private enum CodingKeys: String, CodingKey {
        case version, exportDate, addresses
    }
    
    init(addresses: [ExportVersionTwoAddress], skippedCount: Int = 0) {
        self.addresses = addresses
        self.exportDate = Date.now.ISO8601Format()
        self.skippedCount = skippedCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(String.self, forKey: .version)
        guard decodedVersion == version else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Unsupported version: \(decodedVersion). Expected version: \(version)."
            )
        }
        exportDate = try container.decode(String.self, forKey: .exportDate)
        let raw = try container.decode([LossyElement<ExportVersionTwoAddress>].self, forKey: .addresses)
        let valid = raw.compactMap(\.value).filter(\.isValid)
        (addresses, skippedCount) = keepUnique(valid, total: raw.count, id: \.id, email: \.email)
    }

    /// Encodes the object to JSON string
    func toJSON(prettyPrinted: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        let data = try encoder.encode(self)
        guard let jsonString = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(self, .init(
                codingPath: [],
                debugDescription: "Failed to convert data to UTF-8 string."
            ))
        }
        return jsonString
    }
    
    /// Encodes the object to JSON data
    func toJSON(prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        do {
            return try encoder.encode(self)
        } catch {
            throw ExportError.objectToDataConversionFailed
        }
    }
    
    static let csvHeader = "Address Name,Email,Password,Archived,Created At,ID"

    func toCSV() -> String {
        var csv = Self.csvHeader + "\n"
        for address in addresses {
            let row = [
                address.addressName ?? "",
                address.email,
                address.password,
                address.archived,
                address.createdAt,
                address.id,
            ]
            .map { "\"\(CSVSafety.neutralizeFormula($0).replacingOccurrences(of: "\"", with: "\"\""))\"" }
            .joined(separator: ",")

            csv.append(row + "\n")
        }
        return csv
    }

    /// Builds an export from CSV text produced by `toCSV()` (header row required).
    /// Rows with too few columns, or without an email, password or id, count as skipped.
    static func fromCSV(_ text: String) -> ExportVersionTwo? {
        let rows = CSVSafety.parse(text)
        guard let header = rows.first,
              header.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) == csvHeader.lowercased().components(separatedBy: ",")
        else { return nil }
        let dataRows = rows.dropFirst().filter { !($0.count == 1 && $0[0].isEmpty) }
        let parsed: [ExportVersionTwoAddress] = dataRows.compactMap { row in
            guard row.count >= 6 else { return nil }
            let cells = row.map(CSVSafety.restoreFormula)
            let name = cells[0].trimmingCharacters(in: .whitespacesAndNewlines)
            return ExportVersionTwoAddress(
                addressName: name.isEmpty ? nil : name,
                id: cells[5].trimmingCharacters(in: .whitespacesAndNewlines),
                email: cells[1].trimmingCharacters(in: .whitespacesAndNewlines),
                password: cells[2],
                archived: cells[3],
                createdAt: cells[4].trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        let valid = parsed.filter(\.isValid)
        let (unique, skipped) = keepUnique(valid, total: dataRows.count, id: \.id, email: \.email)
        return ExportVersionTwo(addresses: unique, skippedCount: skipped)
    }
}

/// CSV helpers: spreadsheet formula neutralising and a quote-aware parser.
enum CSVSafety {
    private static let formulaTriggers: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]

    /// Prefixes a single quote to cells a spreadsheet would run as a formula.
    /// A cell is affected when, after any leading quotes, the next character is a trigger.
    static func neutralizeFormula(_ value: String) -> String {
        guard let first = value.drop(while: { $0 == "'" }).first, formulaTriggers.contains(first) else { return value }
        return "'" + value
    }

    /// Reverses `neutralizeFormula`.
    static func restoreFormula(_ value: String) -> String {
        guard value.hasPrefix("'") else { return value }
        let rest = String(value.dropFirst())
        return neutralizeFormula(rest) == value ? rest : value
    }

    /// Splits CSV text into rows of cells. Handles quoted cells, doubled quotes, embedded newlines, CRLF and a BOM.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var cell = String.UnicodeScalarView()
        var inQuotes = false
        var scalars = Array(text.unicodeScalars)[...]
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }

        func endCell() {
            row.append(String(cell))
            cell = String.UnicodeScalarView()
        }
        func endRow() {
            endCell()
            rows.append(row)
            row = []
        }

        var index = scalars.startIndex
        while index < scalars.endIndex {
            let c = scalars[index]
            let next = scalars.index(after: index) < scalars.endIndex ? scalars[scalars.index(after: index)] : nil
            if inQuotes {
                if c == "\"" {
                    if next == "\"" {
                        cell.append(c)
                        index = scalars.index(after: index)
                    } else {
                        inQuotes = false
                    }
                } else {
                    cell.append(c)
                }
            } else if c == "\"" {
                inQuotes = true
            } else if c == "," {
                endCell()
            } else if c == "\r" {
                if next == "\n" { index = scalars.index(after: index) }
                endRow()
            } else if c == "\n" {
                endRow()
            } else {
                cell.append(c)
            }
            index = scalars.index(after: index)
        }
        if !cell.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}

struct ExportVersionTwoAddress: Codable, Hashable, Identifiable {
    let addressName: String?
    let id: String
    let email: String
    let password: String
    let archived: String
    let createdAt: String
    
    var createdAtDate: Date {
        createdAt.validateAndToDate() ?? Date.now
    }

    /// Accepts "Yes" in any case (also "true" / "1"); anything else is not archived.
    var isArchived: Bool {
        ["yes", "true", "1"].contains(archived.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// An entry needs an id, a plausible email and a password to be importable.
    var isValid: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && looksLikeEmail(email)
            && !password.isEmpty
    }
    
    var ifNameElseAddress: String {
        if let name = addressName, !name.isEmpty {
            return name
        } else {
            return email
        }
    }
        
    var ifNameThenAddress: String {
        if let name = addressName, !name.isEmpty {
            return email
        } else {
            return ""
        }
    }
}

// MARK: - Export Version One models
struct ExportVersionOne: Codable {
    static let staticVersion: String = "1.0.0"
    let version: String = "1.0.0"
    let exportDate: String
    let addresses: [ExportVersionOneAddress]
    /// Entries in the file that were malformed, invalid or duplicated and therefore left out of `addresses`.
    let skippedCount: Int

    private enum CodingKeys: String, CodingKey {
        case version, exportDate, addresses
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(String.self, forKey: .version)
        guard decodedVersion == version else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Unsupported version: \(decodedVersion). Expected version: \(version)."
            )
        }
        exportDate = try container.decode(String.self, forKey: .exportDate)
        let raw = try container.decode([LossyElement<ExportVersionOneAddress>].self, forKey: .addresses)
        let valid = raw.compactMap(\.value).filter(\.isValid)
        (addresses, skippedCount) = keepUnique(valid, total: raw.count, id: \.id, email: \.authenticatedUser.account.address)
    }
    
    /// Encodes the object to JSON data or a JSON string
    func toJSON(prettyPrinted: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        let data = try encoder.encode(self)
        guard let jsonString = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(self, .init(
                codingPath: [],
                debugDescription: "Failed to convert data to UTF-8 string."
            ))
        }
        return jsonString
    }
}

struct ExportVersionOneAddress: Codable, Equatable, Identifiable, Hashable {
    var id: String {
        authenticatedUser.account.id
    }
    let addressName: String
    let authenticatedUser: AuthenticatedUser
    let password: String

    var isValid: Bool {
        !authenticatedUser.account.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && looksLikeEmail(authenticatedUser.account.address)
            && !password.isEmpty
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(authenticatedUser.account.id)
        hasher.combine(authenticatedUser.account.address)
    }

    static func == (lhs: ExportVersionOneAddress, rhs: ExportVersionOneAddress) -> Bool {
        return lhs.authenticatedUser.account.id == rhs.authenticatedUser.account.id
        
    }
}

struct AuthenticatedUser: Codable, Equatable {
    var account: ExportedAccountVOne
    let password: String
    let token: String
}

struct ExportedAccountVOne: Codable, Equatable {
    let id: String
    let address: String
    let quota: Int
    let used: Int
    let isDisabled: Bool
    let isDeleted: Bool
    let createdAt: String
    let updatedAt: String
}
