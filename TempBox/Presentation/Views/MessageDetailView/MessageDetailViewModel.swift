//
//  MessageDetailViewModel.swift
//  TempBox
//
//  Created by Rishi Singh on 13/06/25.
//

import Foundation
import Observation

@Observable
@MainActor
class MessageDetailViewModel {
    // MARK: - MessageDetail view properties
    var showMessageInfoSheet = false
    var showAttachmentsSheet = false

    // MARK: - Remote images
    /// Message the user chose "Show Images" for. Never saved.
    var imagesShownForMessageId: String? = nil

    func showsRemoteImages(for message: Message, global: Bool, store: AddressStore) -> Bool {
        imagesShownForMessageId == message.remoteId
            || (global && !store.blocksRemoteImages(addressId: message.addressId))
    }

    /// Emails that point at remote images, found when their page is built.
    var messageIdsWithRemoteImages: Set<String> = []

    /// True when the email has images that are still blocked, so "Show Images" has something to do.
    func canShowImages(for message: Message, global: Bool, store: AddressStore) -> Bool {
        messageIdsWithRemoteImages.contains(message.remoteId)
            && !showsRemoteImages(for: message, global: global, store: store)
    }

    // MARK: - Attachment View navigation properties
    var selectedAttachment: AttachmentInfo? = nil

    // MARK: - Attachment view properties
    var showShareAttachmentSheet = false

    var showSaveAttachmentSheet = false
    /// Used on macOS only, will be set when user selects save option from the attachments list
    var selectedAttachmentForExport: AttachmentDownload? = nil

    var downloadedAttachments: [String: AttachmentDownload] = [:]   // attachmentId: downloadedFile
    var isDownloadingTracker: [String: Bool] = [:]                   // attachmentId: status
    var downloadErrorTracker: [String: String] = [:]                 // attachmentId: errorMessage

    // Share email to .eml and .pdf properties
    var messageEMLData: Data = Data()
    var messagePDFData: Data = Data()
    var messageEMLURL: URL? = nil
    var messagePDFURL: URL? = nil
    var shareFileError: String? = nil
    var showShareEmailSheet: Bool = false
    var showEMLExporter: Bool = false
    var showPDFExporter: Bool = false
    var isLoadingMessageData: Bool = true

    func downloadAttachments(_ attachments: [AttachmentInfo], of message: Message, using store: AddressStore) async {
        downloadErrorTracker = [:]
        let (messageId, accountId) = (message.remoteId, message.addressId)
        attachments.forEach { isDownloadingTracker[$0.id] = true }

        await withTaskGroup(of: Void.self) { group in
            for attachment in attachments {
                group.addTask { @MainActor in
                    do {
                        self.downloadedAttachments[attachment.id] = try await store.downloadAttachment(
                            attachment, messageId: messageId, accountId: accountId)
                        self.downloadErrorTracker.removeValue(forKey: attachment.id)
                    } catch {
                        self.downloadedAttachments.removeValue(forKey: attachment.id)
                        self.downloadErrorTracker[attachment.id] = error.localizedDescription
                    }
                    self.isDownloadingTracker[attachment.id] = false
                }
            }
        }
    }

    func clearAttachmentData() {
        downloadedAttachments.values.forEach { a in
            a.cleanupTemporaryFile()
        }
        downloadedAttachments = [:]
        isDownloadingTracker = [:]
        downloadErrorTracker = [:]
        selectedAttachment = nil
        showSaveAttachmentSheet = false
    }

    func resetMessageData() {
        messageEMLData = Data()
        messagePDFData = Data()
        messageEMLURL = nil
        messagePDFURL = nil
        shareFileError = nil
        isLoadingMessageData = false
    }
}
