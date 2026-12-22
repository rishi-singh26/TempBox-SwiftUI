//
//  WindowState.swift
//  TempBox
//
//  What one window is showing. Mail data is shared through AddressStore;
//  selection, navigation and error alerts belong to the window.
//

import SwiftUI

@Observable
@MainActor
final class WindowState {
    var selectedAddress: Address? {
        willSet { selectedMessage = nil }
        didSet {
            selectedAddressId = selectedAddress?.id
            guard let id = selectedAddressId, id != KUnifiedInboxId else { return }
            store.prioritize(addressId: id)
        }
    }
    var selectedMessage: Message? {
        didSet {
            selectedMessageKey = selectedMessage.map { ($0.remoteId, $0.addressId) }
            if let message = selectedMessage, !message.isSeen, !deferMarkSeen {
                store.markSeen(message)
            }
        }
    }
    var showUnifiedInbox = false
    /// Navigation stack of iPhone and iPad.
    var path = NavigationPath()

    var errorMessage: String?
    var showError = false

    /// Ids of the selection, so removals never have to read a deleted model.
    /// Set while `selectNeighbor` selects, so that the email is not marked read yet.
    @ObservationIgnored private var deferMarkSeen = false
    @ObservationIgnored private var selectedAddressId: String?
    @ObservationIgnored private var selectedMessageKey: (remoteId: String, addressId: String)?
    private let store: AddressStore

    init(store: AddressStore) {
        self.store = store
        store.register(self)
    }

    /// How long an email opened with the previous/next buttons must stay open before it counts as read.
    static let neighborReadDelay: Duration = .milliseconds(400)

    /// Opens the email next to the open one (previous/next buttons). It is not marked read now:
    /// quick taps pass emails that are never shown, and those must stay unread.
    func selectNeighbor(_ message: Message) {
        deferMarkSeen = true
        defer { deferMarkSeen = false }
        selectedMessage = message
    }

    /// Marks the email read if it is still the open one. Called after it has stayed open.
    func markSeenIfStillOpen(remoteId: String) {
        guard let message = selectedMessage, message.remoteId == remoteId, !message.isSeen else { return }
        store.markSeen(message)
    }

    /// Selecting in the unified inbox also selects the message's address.
    func updateMessageSelection(message: Message?) {
        guard let message, let address = store.address(id: message.addressId) else { return }
        selectedAddress = address
        selectedMessage = message
    }

    // MARK: - Removals (from any window)

    func messageWasRemoved(remoteId: String) {
        if selectedMessageKey?.remoteId == remoteId { selectedMessage = nil }
    }

    func addressWasRemoved(id: String) {
        if selectedMessageKey?.addressId == id { selectedMessage = nil }
        guard selectedAddressId == id else { return }
        // The unified inbox stays open; only the address behind its selection is gone.
        selectedAddress = showUnifiedInbox ? Address.empty(id: KUnifiedInboxId) : nil
    }

    // MARK: - Errors

    func show(error message: String) {
        errorMessage = message
        showError = true
    }

    func clearError() {
        errorMessage = nil
        showError = false
    }
}
