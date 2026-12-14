//
//  FileService.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import Foundation

class FileService {
    static func listFilesInApplicationSupportDirectory() -> [URL]? {
        do {
            let supportDir = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            
            let fileURLs = try FileManager.default.contentsOfDirectory(
                at: supportDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            
            return fileURLs
        } catch {
            print("Error accessing Application Support directory: \(error)")
            return nil
        }
    }
    
    static func getFileContentFromFileImporterResult(_ result: Result<[URL], any Error>) -> (Data?, String?, String) {
        do {
            guard let selectedFile: URL = try result.get().first else { return (nil, nil, "Invalid URL") }
            
            return getFileContentsFromURL(url: selectedFile)
        } catch {
            return (nil, nil, "Failed to read file: \(error.localizedDescription)")
        }
    }
    
    /// Largest import file accepted. Export files are a few KB.
    static let maxImportFileSize = 5_000_000

    static func getFileContentsFromURL(url: URL) -> (Data?, String?, String) {
        // Files outside the sandbox need the scope; files we can already read (e.g. in our container) return false.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxImportFileSize {
                return (nil, nil, "The file is too large to be an export file.")
            }
            let data = try Data(contentsOf: url)
            guard let content = String(data: data, encoding: .utf8) else {
                return (nil, nil, "The file is not valid UTF-8 text.")
            }
            return (data, content, "Success")
        } catch {
            return (nil, nil, "Failed to read file: \(error.localizedDescription)")
        }
    }
}
