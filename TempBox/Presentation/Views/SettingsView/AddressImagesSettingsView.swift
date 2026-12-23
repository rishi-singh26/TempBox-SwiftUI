//
//  AddressImagesSettingsView.swift
//  TempBox
//

import SwiftUI
import SwiftData

/// Sheet listing every address with its own switch for showing images in emails.
struct AddressImagesSettingsView: View {
    @Environment(AppStore.self) private var appStore
    @Environment(AddressStore.self) private var addressStore
    @Environment(\.dismiss) private var dismiss

    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted },
           sort: \Address.createdAt, order: .reverse)
    private var addresses: [Address]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if addresses.isEmpty {
                        Text("No addresses")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(addresses) { address in
                        addressToggle(address)
                    }
                } footer: {
                    Text("Turn an address off to block images in its emails. Other addresses keep showing them.")
                }
            }
#if os(macOS)
            .formStyle(.grouped)
#endif
            .navigationTitle("Images by Address")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
#if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
#endif
        // The switches mean nothing while images are off.
        .onChange(of: appStore.loadRemoteImages) {
            if !appStore.loadRemoteImages { dismiss() }
        }
    }

    private func addressToggle(_ address: Address) -> some View {
        Toggle(isOn: Binding {
            !address.blocksRemoteImages
        } set: { isOn in
            address.blocksRemoteImages = !isOn
            addressStore.updateAddress(address)
        }) {
            Text(address.ifNameElseAddress)
            if !address.ifNameThenAddress.isEmpty {
                Text(address.ifNameThenAddress)
            }
        }
    }
}
