//
//  ExportAddressesView.swift
//  TempBox
//
//  Created by Rishi Singh on 02/05/25.
//

import SwiftUI
import SwiftData

struct ExportAddressesView: View {
    @Environment(SettingsViewModel.self) private var settingsViewModel
        
    @State private var showExportAlert: Bool = false
    
    @Query(filter: #Predicate<Address> { !$0.isDeleted }, sort: [SortDescriptor(\Address.createdAt, order: .reverse)])
    private var addresses: [Address]
    
    var body: some View {
        @Bindable var settingsViewModel = settingsViewModel
        Group {
#if os(iOS)
            IOSView()
#elseif os(macOS)
            MacOSView()
#endif
        }
        .onAppear(perform: {
            showExportAlert = true
        })
        .alert("Alert!", isPresented: $showExportAlert) {
            Button("I Understand") {}
        } message: {
            Text("The exported addresses can be used to login and read your emails. Please store them securly.")
        }
        .navigationTitle("Export Addresses")
    }
    
#if os(iOS)
    @ViewBuilder
    private func IOSView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        List(addresses, id: \.self, selection: $settingsViewModel.selectedExportAddresses) { address in
            HStack {
                VStack(alignment: .leading) {
                    HStack {
                        Text(address.ifNameElseAddress)
                        Spacer()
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
        .environment(\.editMode, .constant(.active))
        .toolbar {
            Menu {
                Text("Choose Export Type")
                    .disabled(true)
                    .font(.caption)
                Divider()
                ForEach(ExportTypes.allCases) { type in
                    Button {
                        settingsViewModel.selectedExportType = type
                    } label: {
                        Label(type.displayName, systemImage: type.symbol)
                    }
                }
            } label: {
                Label(settingsViewModel.selectedExportType.displayName, systemImage: settingsViewModel.selectedExportType.symbol)
            }
        }
        .toolbar(content: {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Unselect All") {
                    settingsViewModel.selectedExportAddresses = []
                }
                Button("Select All") {
                    settingsViewModel.selectedExportAddresses = Set(addresses)
                }
                Spacer()
                Button("Export") {
                    settingsViewModel.exportAddresses()
                }
                .disabled(settingsViewModel.selectedExportAddresses.isEmpty)
            }
        })
        .navigationBarTitleDisplayMode(.inline)
        .background(content: {
            ExporterView()
        })
    }
#endif
    
#if os(macOS)
    @ViewBuilder
    private func MacOSView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        // using this exportTypeSelectionBinding binding because simply binding the "settingsViewModel.selectedExportType" gave error "Publishing changes from within view updates is not allowed, this will cause undefined behavior."
        let exportTypeSelectionBinding = Binding {
            settingsViewModel.selectedExportType
        } set: { newVal in
            Task { @MainActor in
                settingsViewModel.selectedExportType = newVal
            }
        }

        VStack(alignment: .leading) {
            MacCustomSection {
                HStack {
                    Text("Export Type")
                    Spacer()
                    Picker("", selection: exportTypeSelectionBinding) {
                        ForEach(ExportTypes.allCases) { exportType in
                            Text(exportType.displayName).tag(exportType)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 250)
                }
            }
            .padding(.top)
            MacCustomSection {
                VStack {
                    AddressView()
                    SelectionButtons()
                }
            }
            .padding(.bottom)
        }
        .background(content: {
            ExporterView()
        })
    }
    
    @ViewBuilder
    private func AddressView() -> some View {
        List {
            ForEach(addresses) { address in
                HStack {
                    Toggle("", isOn: Binding(get: {
                        settingsViewModel.selectedExportAddresses.contains(address)
                    }, set: { newVal in
                        if newVal {
                            settingsViewModel.selectedExportAddresses.insert(address)
                        } else {
                            settingsViewModel.selectedExportAddresses.remove(address)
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
    
    @ViewBuilder
    private func SelectionButtons() -> some View {
        HStack {
            Spacer()
            Button("Unselect All", role: .cancel) {
                settingsViewModel.selectedExportAddresses = []
            }
            Button("Select All") {
                settingsViewModel.selectedExportAddresses = Set(addresses)
            }
            Button("Export") {
                settingsViewModel.exportAddresses()
            }
            .buttonStyle(.borderedProminent)
            .disabled(settingsViewModel.selectedExportAddresses.isEmpty)
        }
    }
#endif
    
    @ViewBuilder
    private func ExporterView() -> some View {
        @Bindable var settingsViewModel = settingsViewModel
        Group {
            if settingsViewModel.selectedExportType == .encoded {
                EmptyView()
                    .fileExporter(
                        isPresented: $settingsViewModel.isExportingTextFile,
                        document: settingsViewModel.textFileDocument,
                        contentType: TextFileDocument.contentType,
                        defaultFilename: "\(settingsViewModel.exportFileName).txt",
                        onCompletion: settingsViewModel.handleExport
                    )
            } else if settingsViewModel.selectedExportType == .JSON {
                EmptyView()
                    .fileExporter(
                        isPresented: $settingsViewModel.isExportingJSONFile,
                        document: settingsViewModel.jsonFileDocument,
                        contentType: JSONFileDocument.contentType,
                        defaultFilename: "\(settingsViewModel.exportFileName).json",
                        onCompletion: settingsViewModel.handleExport
                    )
            } else if settingsViewModel.selectedExportType == .CSV {
                EmptyView()
                    .fileExporter(
                        isPresented: $settingsViewModel.isExportingCSVFile,
                        document: settingsViewModel.csvFileDocument,
                        contentType: CSVFileDocument.contentType,
                        defaultFilename: "\(settingsViewModel.exportFileName).csv",
                        onCompletion: settingsViewModel.handleExport
                    )
            }
        }
    }
}

/// Small capsule tag that marks archived addresses in the import and export lists.
struct ArchivedBadge: View {
    var body: some View {
        Text("Archived")
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.2)))
            .foregroundStyle(.orange)
    }
}
