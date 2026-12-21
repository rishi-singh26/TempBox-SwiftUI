//
//  ArchiveView.swift
//  TempBox
//
//  Created by Rishi Singh on 12/06/25.
//

import SwiftUI
import SwiftData

struct ArchiveView: View {
    @Environment(SettingsViewModel.self) private var settingsViewModel
    @Environment(AddressStore.self) private var addressStore
    
    @Query(filter: #Predicate<Address> { $0.isArchived && !$0.isDeleted }, sort: [SortDescriptor(\Address.createdAt, order: .reverse)])
    private var archivedAddresses: [Address]
    
    var body: some View {
        @Bindable var settingsViewModel = settingsViewModel
#if os(iOS)
        IOSView()
#elseif os(macOS)
        MacOSView()
#endif
    }
    
#if os(iOS)
    @ViewBuilder
    private func IOSView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        Group {
            if !archivedAddresses.isEmpty {
                List(archivedAddresses, id: \.self, selection: $settingsViewModel.selectedArchivedAddresses) { address in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(address.ifNameElseAddress)
                            Text(address.ifNameThenAddress)
                                .font(.caption.bold())
                            if let safeErrMess = settingsViewModel.errorDict[address.id] {
                                Text(safeErrMess)
                                    .font(.caption.bold())
                                    .foregroundStyle(.red)
                            }
                        }
                        Spacer()
                    }
                }
            } else {
                EmptyArchiveView()
            }
        }
        .environment(\.editMode, .constant(.active))
        .toolbar(content: {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(!archivedAddresses.isEmpty && settingsViewModel.selectedArchivedAddresses.count == archivedAddresses.count ? "Unselect All" : "Select All") {
                    settingsViewModel.selectedArchivedAddresses =
                    settingsViewModel.selectedArchivedAddresses.count == archivedAddresses.count
                    ? []
                    : Set(archivedAddresses)
                }
                .disabled(archivedAddresses.isEmpty)
                Spacer()
                Button("Restore") {
                    Task {
                        await restoreAddresses()
                    }
                }
                .disabled(archivedAddresses.isEmpty || settingsViewModel.selectedArchivedAddresses.isEmpty)
                Button("Delete", role: .destructive) {
                    settingsViewModel.showArchAddrDeleteConf = true
                }
                .disabled(archivedAddresses.isEmpty || settingsViewModel.selectedArchivedAddresses.isEmpty)
            }
        })
        .navigationTitle("Archived Addresses")
        .navigationBarTitleDisplayMode(.inline)
    }
#endif
    
#if os(macOS)
    @ViewBuilder
    private func MacOSView() -> some View {
        VStack(alignment: .leading) {
            MacCustomSection {
                VStack {
                    if archivedAddresses.isEmpty {
                        EmptyArchiveView()
                    } else {
                        AddressView()
                    }
                    SelectionButtons()
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Archived Addresses")
    }
    
    @ViewBuilder
    private func AddressView() -> some View {
        List {
            ForEach(archivedAddresses) { address in
                HStack {
                    Toggle("", isOn: Binding(get: {
                        settingsViewModel.selectedArchivedAddresses.contains(address)
                    }, set: { newVal in
                        if newVal {
                            settingsViewModel.selectedArchivedAddresses.insert(address)
                        } else {
                            settingsViewModel.selectedArchivedAddresses.remove(address)
                        }
                    }))
                    .toggleStyle(.checkbox)
                    VStack(alignment: .leading) {
                        Text(address.ifNameElseAddress)
                            .font(.body)
                        Text(address.ifNameThenAddress)
                            .font(.caption)
                    }
                    Spacer()
                    if let safeErrMess = settingsViewModel.errorDict[address.id] {
                        Text(safeErrMess)
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func SelectionButtons() -> some View {
        HStack {
            Spacer()
            Button("Unselect All", role: .cancel) {
                settingsViewModel.selectedArchivedAddresses = []
            }
            .disabled(archivedAddresses.isEmpty)
            Button("Select All") {
                settingsViewModel.selectedArchivedAddresses = Set(archivedAddresses)
            }
            .disabled(archivedAddresses.isEmpty)
            Button("Restore") {
                Task {
                    await restoreAddresses()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(archivedAddresses.isEmpty || settingsViewModel.selectedArchivedAddresses.isEmpty)
            Button("Delete", role: .destructive) {
                settingsViewModel.showArchAddrDeleteConf = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(archivedAddresses.isEmpty || settingsViewModel.selectedArchivedAddresses.isEmpty)
        }
    }
#endif
    
    private func EmptyArchiveView() -> some View {
        ContentUnavailableView(
            "No Archived Addresses",
            systemImage: "archivebox",
            description: Text("Addresses you archive appear here, where you can restore or delete them.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func restoreAddresses() async {
        var errorMap: [String: String] = [:]
        if settingsViewModel.selectedArchivedAddresses.isEmpty {
            settingsViewModel.showAlert(with: "Select addresses to restore.")
            settingsViewModel.errorDict = errorMap
            return
        }
        
        await withTaskGroup(of: (String, String?)?.self) { group in
            for address in settingsViewModel.selectedArchivedAddresses {
                group.addTask {
                    let (status, message) = await self.addressStore.loginAndRestore(address)
                    return status ? nil : (address.id, message)
                }
            }
            
            for await result in group {
                if let (id, message) = result {
                    errorMap[id] = message
                }
            }
        }
        
        settingsViewModel.selectedArchivedAddresses.removeAll()
        settingsViewModel.errorDict = errorMap
    }
}
