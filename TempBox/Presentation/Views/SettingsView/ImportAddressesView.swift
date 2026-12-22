//
//  ImportAddressesView.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import SwiftUI
import SwiftData

struct ImportAddressesView: View {
    @Environment(SettingsViewModel.self) private var settingsViewModel
    @Environment(AddressStore.self) private var addressStore
    
    @Query(filter: #Predicate<Address> { !$0.isDeleted }, sort: [SortDescriptor(\Address.createdAt, order: .reverse)])
    private var addresses: [Address]
    
    /// False before a file is chosen, and when nothing in it is left to import.
    private var hasImportableAddresses: Bool {
        switch settingsViewModel.importDataVersion {
        case ExportVersionOne.staticVersion:
            !settingsViewModel.getV1Addresses(addresses: addresses).isEmpty
        case ExportVersionTwo.staticVersion:
            !settingsViewModel.getV2Addresses(addresses: addresses).isEmpty
        default:
            false
        }
    }
    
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
            if settingsViewModel.importDataVersion != nil {
                if settingsViewModel.importDataVersion == ExportVersionOne.staticVersion {
                    let v1Addresses = settingsViewModel.getV1Addresses(addresses: addresses)
                    if v1Addresses.isEmpty { NothingToImportView() } else {
                        List(
                            v1Addresses,
                            id: \.self,
                            selection: $settingsViewModel.selectedV1Addresses
                        ) { address in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(address.addressName.isEmpty ? address.authenticatedUser.account.address : address.addressName)
                                    Text(address.addressName.isEmpty ? "" : address.authenticatedUser.account.address)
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
                    }
                } else if settingsViewModel.importDataVersion == ExportVersionTwo.staticVersion {
                    let v2Addresses = settingsViewModel.getV2Addresses(addresses: addresses)
                    if v2Addresses.isEmpty { NothingToImportView() } else {
                        List(
                            settingsViewModel.getV2Addresses(addresses: addresses),
                            id: \.self,
                            selection: $settingsViewModel.selectedV2Addresses
                        ) { address in
                            HStack {
                                VStack(alignment: .leading) {
                                    HStack {
                                        Text(address.ifNameElseAddress)
                                        if address.isArchived { ArchivedBadge() }
                                    }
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
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("Import Addresses", systemImage: "square.and.arrow.down")
                } description: {
                    Text("Choose a TempBox export file (.txt, .json or .csv) to import your addresses.")
                } actions: {
                    Button {
                        settingsViewModel.pickFileForImport()
                    } label: {
                        Label("Choose File", systemImage: "text.document")
                            .fontWeight(.semibold)
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                    }
                    .prominentGlassButtonStyle()
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .toolbar {
            Button("Choose File") {
                settingsViewModel.pickFileForImport()
            }
        }
        .toolbar(content: {
            ToolbarItemGroup(placement: .bottomBar) {
                if hasImportableAddresses {
                    Button("Unselect All") {
                        settingsViewModel.unSelectAllAddresses()
                    }
                    Button("Select All") {
                        settingsViewModel.selectAllAddresses(addresses: addresses)
                    }
                }
                Spacer()
                Button("Import") {
                    Task {
                        await importAddresses { errorDictionary in
                            settingsViewModel.errorDict = errorDictionary
                        }
                    }
                }
                .disabled(settingsViewModel.isImportButtonDisabled)
            }
        })
        .navigationTitle("Import Addresses")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $settingsViewModel.isPickingFile,
            allowedContentTypes: [.plainText, .json, .commaSeparatedText],
            allowsMultipleSelection: false
        ) { result in
            settingsViewModel.importData(from: result)
        }
    }
#endif
    
#if os(macOS)
    @ViewBuilder
    private func MacOSView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        VStack(alignment: .leading) {
            MacCustomSection {
                HStack {
                    Text("Import from file")
                    Spacer()
                    Button("Choose File") {
                        settingsViewModel.pickFileForImport()
                    }
                }
            }
            .padding(.top)
            if settingsViewModel.v1ImportData == nil && settingsViewModel.v2ImportData == nil {
                Spacer()
            }
            if settingsViewModel.v1ImportData != nil || settingsViewModel.v2ImportData != nil {
                MacCustomSection {
                    VStack {
                        AddressView()
                        SelectionButtons()
                    }
                }
                .padding(.bottom)
            }
        }
        .navigationTitle("Import Addresses")
        .fileImporter(
            isPresented: $settingsViewModel.isPickingFile,
            allowedContentTypes: [.plainText, .json, .commaSeparatedText],
            allowsMultipleSelection: false
        ) { result in
            settingsViewModel.importData(from: result)
        }
    }
    
    @ViewBuilder
    private func AddressView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        Group {
            if settingsViewModel.importDataVersion == ExportVersionOne.staticVersion {
                List(
                    settingsViewModel.getV1Addresses(addresses: addresses),
                    id: \.self,
                    selection: $settingsViewModel.selectedV1Addresses
                ) { address in
                    HStack {
                        Toggle("", isOn: Binding(get: {
                            settingsViewModel.selectedV1Addresses.contains(address)
                        }, set: { newVal in
                            if newVal {
                                settingsViewModel.selectedV1Addresses.insert(address)
                            } else {
                                settingsViewModel.selectedV1Addresses.remove(address)
                            }
                        }))
                        .toggleStyle(.checkbox)
                        VStack(alignment: .leading) {
                            Text(address.addressName.isEmpty ? address.authenticatedUser.account.address : address.addressName)
                                .font(.body)
                            Text(address.addressName.isEmpty ? "" : address.authenticatedUser.account.address)
                                .font(.caption)
                        }
                        Spacer()
                        if let safeErrMess = settingsViewModel.errorDict[address.id] {
                            Text(safeErrMess)
                        }
                    }
                }
            } else if settingsViewModel.importDataVersion == ExportVersionTwo.staticVersion {
                List(
                    settingsViewModel.getV2Addresses(addresses: addresses),
                    id: \.self,
                    selection: $settingsViewModel.selectedV2Addresses
                ) { address in
                    HStack {
                        Toggle("", isOn: Binding(get: {
                            settingsViewModel.selectedV2Addresses.contains(address)
                        }, set: { newVal in
                            if newVal {
                                settingsViewModel.selectedV2Addresses.insert(address)
                            } else {
                                settingsViewModel.selectedV2Addresses.remove(address)
                            }
                        }))
                        .toggleStyle(.checkbox)
                        VStack(alignment: .leading) {
                            HStack {
                                Text(address.ifNameElseAddress)
                                    .font(.body)
                                if address.isArchived { ArchivedBadge() }
                            }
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
    }
    
    @ViewBuilder
    private func SelectionButtons() -> some View {
        HStack {
            Spacer()
            if hasImportableAddresses {
                Button("Unselect All", role: .cancel) {
                    settingsViewModel.unSelectAllAddresses()
                }
                Button("Select All") {
                    settingsViewModel.selectAllAddresses(addresses: addresses)
                }
            }
            Button("Import") {
                Task {
                    await importAddresses { errorDictionary in
                        settingsViewModel.errorDict = errorDictionary
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(settingsViewModel.isImportButtonDisabled)
        }
    }
#endif
    
    /// Imports the selected addresses. The service decides about duplicates, so every failure is reported.
    /// Addresses that failed stay selected so the user can retry them.
    private func importAddresses(completion: @escaping ([String: String]) -> Void) async {
        var errorMap: [String: String] = [:]

        if settingsViewModel.importDataVersion == ExportVersionOne.staticVersion {
            let selected = settingsViewModel.selectedV1Addresses
            guard !selected.isEmpty else { return completion([:]) }

            await withTaskGroup(of: (String, String?).self) { group in
                for address in selected {
                    group.addTask {
                        let (status, message) = await self.addressStore.loginAndSave(v1Address: address)
                        return (address.id, status ? nil : message)
                    }
                }
                for await (id, message) in group {
                    if let message { errorMap[id] = message }
                }
            }
            settingsViewModel.selectedV1Addresses = selected.filter { errorMap[$0.id] != nil }
        } else if settingsViewModel.importDataVersion == ExportVersionTwo.staticVersion {
            let selected = settingsViewModel.selectedV2Addresses
            guard !selected.isEmpty else { return completion([:]) }

            await withTaskGroup(of: (String, String?).self) { group in
                for address in selected {
                    group.addTask {
                        let (status, message) = await self.addressStore.loginAndSave(v2Address: address)
                        return (address.id, status ? nil : message)
                    }
                }
                for await (id, message) in group {
                    if let message { errorMap[id] = message }
                }
            }
            settingsViewModel.selectedV2Addresses = selected.filter { errorMap[$0.id] != nil }
        }
        completion(errorMap)
    }
}

/// Shown after a file is loaded when every address in it is already in TempBox (or was just imported).
private struct NothingToImportView: View {
    var body: some View {
        ContentUnavailableView(
            "Nothing to Import",
            systemImage: "checkmark.circle",
            description: Text("All addresses in this file are already in TempBox.")
        )
    }
}
