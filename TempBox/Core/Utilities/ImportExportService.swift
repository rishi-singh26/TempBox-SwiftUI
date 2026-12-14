//
//  ImportExportService.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import Foundation

class ImportExportService {
    /// Decodes file content that is Base64-encoded JSON, plain JSON, or CSV.
    /// Returns exactly one of the V1 / V2 exports on success, otherwise a message describing the failure.
    static func decodeDataForImport(from importContent: String) -> (ExportVersionOne?, ExportVersionTwo?, String) {
        let content = importContent
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return (nil, nil, "The file is empty") }

        if content.hasPrefix("{") {
            return decodeJSON(Data(content.utf8))
        }
        if content.lowercased().hasPrefix("address name,") {
            guard let csv = ExportVersionTwo.fromCSV(content) else {
                return (nil, nil, "The CSV header is not recognised")
            }
            return finish(v2: csv)
        }

        // Base64: tolerate line wrapping and stray whitespace added by editors or email clients.
        let compact = content.filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: compact),
              let json = String(data: data, encoding: .utf8) else {
            return (nil, nil, "Decoding from base64 failed")
        }
        let decoded = json.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return decodeJSON(Data(decoded.utf8))
    }

    private static func decodeJSON(_ jsonData: Data) -> (ExportVersionOne?, ExportVersionTwo?, String) {
        do {
            let versionContainer = try JSONDecoder().decode(VersionContainer.self, from: jsonData)
            switch versionContainer.version {
            case "1.0.0":
                let (decoded, message) = decodeVersionOneData(from: jsonData)
                if let decoded, decoded.addresses.isEmpty { return (nil, nil, emptyMessage(skipped: decoded.skippedCount)) }
                return (decoded, nil, message)
            case "2.0.0":
                let (decoded, message) = decodeVersionTwoData(from: jsonData)
                if let decoded { return finish(v2: decoded) }
                return (nil, nil, message)
            default:
                return (nil, nil, "Unsupported version: \(versionContainer.version)")
            }
        } catch {
            return (nil, nil, "Failed to decode version info: \(error)")
        }
    }

    private static func finish(v2: ExportVersionTwo) -> (ExportVersionOne?, ExportVersionTwo?, String) {
        v2.addresses.isEmpty ? (nil, nil, emptyMessage(skipped: v2.skippedCount)) : (nil, v2, "Success")
    }

    private static func emptyMessage(skipped: Int) -> String {
        skipped > 0 ? "No valid addresses found. \(skipped) invalid or duplicate entries were skipped."
                    : "The file contains no addresses"
    }
    
    private static func decodeVersionOneData(from data: Data) -> (ExportVersionOne?, String) {
        do {
            let decodedData = try JSONDecoder().decode(ExportVersionOne.self, from: data)
            return (decodedData, "Success")
        } catch {
            return (nil, "Decoding failed: \(error)")
        }
    }
    
    private static func decodeVersionTwoData(from data: Data) -> (ExportVersionTwo?, String) {
        do {
            let decodedData = try JSONDecoder().decode(ExportVersionTwo.self, from: data)
            return (decodedData, "Success")
        } catch {
            return (nil, "Decoding failed: \(error)")
        }
    }
}
