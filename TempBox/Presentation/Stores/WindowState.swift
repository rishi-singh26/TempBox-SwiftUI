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
            if let message = selectedMessage, !message.isSeen {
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
    @ObservationIgnored private var selectedAddressId: String?
    @ObservationIgnored private var selectedMessageKey: (remoteId: String, addressId: String)?
    private let store: AddressStore

    init(store: AddressStore) {
        self.store = store
        store.register(self)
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
