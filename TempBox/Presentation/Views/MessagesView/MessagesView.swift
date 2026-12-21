//
//  MessagesView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI

struct MessagesView: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(AddressesViewModel.self) private var addressesViewModel
    @Environment(MessagesViewModel.self) private var controller

    var body: some View {
        if let safeAddress = windowState.selectedAddress {
            MessagesViewBuilder(address: safeAddress)
        } else {
            NoAddressSelectedView()
        }
    }

    @ViewBuilder
    private func MessagesViewBuilder(address: Address) -> some View {
        @Bindable var controller = controller

        PagedMessagesList(accountIds: [address.id], searchText: controller.searchText, selection: selectionBinding)
            .id(address.id)
            .alert("Alert!", isPresented: $controller.showDeleteMessageAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task {
                        guard let messForDeletion = controller.selectedMessForDeletion else { return }
                        controller.selectedMessForDeletion = nil
                        await addressStore.deleteMessage(message: messForDeletion)
                    }
                }
            } message: {
                Text("Are you sure you want to delete this message?")
            }
        .navigationTitle(address.ifNameElseAddress.extractUsername())
        .searchable(text: $controller.searchText)
#if os(iOS)
        .refreshable {
            await addressStore.fetchMessages(for: address)
        }
        .toolbar(content: {
            if !windowState.showUnifiedInbox {
                ToolbarItem {
                    Button("Address Information", systemImage: "info.circle") {
                        addressesViewModel.selectedAddForInfoSheet = address
                        addressesViewModel.isAddressInfoSheetOpen = true
                    }
                    .help("Address information")
                }
            }
        })
#endif
    }

    private var selectionBinding: Binding<Message?> {
        Binding(
            get: { windowState.selectedMessage },
            set: { newVal in
                DispatchQueue.main.async {
                    windowState.selectedMessage = newVal
                }
            }
        )
    }
}

/// Placeholder for the message list and detail while no address is selected.
struct NoAddressSelectedView: View {
    var body: some View {
        ContentUnavailableView(
            "No Address Selected",
            systemImage: "tray",
            description: Text("Select an address to see its messages.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
