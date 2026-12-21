//
//  UnifiedMessagesView.swift
//  TempBox
//
//  Created by Rishi Singh on 26/07/25.
//

import SwiftUI
import SwiftData

struct UnifiedMessagesView: View {
    @Environment(AddressStore.self) private var addressStore
    @Environment(WindowState.self) private var windowState
    @Environment(MessagesViewModel.self) private var controller

    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted })
    private var addresses: [Address]

    var body: some View {
        @Bindable var controller = controller

        PagedMessagesList(accountIds: addresses.map(\.id), searchText: controller.searchText,
                          selection: selectionBinding)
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
        .navigationTitle("All Inboxes")
        .searchable(text: $controller.searchText)
#if os(iOS)
        .refreshable {
            await addressStore.fetchAddresses()
        }
#endif
    }

    private var selectionBinding: Binding<Message?> {
        Binding(
            get: { windowState.selectedMessage },
            set: { newVal in
                Task { windowState.updateMessageSelection(message: newVal) }
            }
        )
    }
}
