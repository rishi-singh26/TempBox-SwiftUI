//
//  NetworkMonitorCheckView.swift
//  TempBox
//
//  Created by Rishi Singh on 23/04/26.
//

import SwiftUI
import SwiftData

struct NetworkMonitorCheckView: View {
    @Environment(\.isNetworkConnected) private var isConnected
    @State private var userDismissed: Bool = false

    private var sheetBinding: Binding<Bool> {
        Binding(
            get: { !(isConnected ?? true) && !userDismissed },
            set: { if !$0 { userDismissed = true } }
        )
    }

    var body: some View {
        AppUpdateCheckView()
            .sheet(isPresented: sheetBinding) {
                NetworkMonitorView()
                    .presentationDetents([.height(310)])
            }
            .onChange(of: isConnected) { _, newValue in
                if newValue == false {
                    userDismissed = false
                }
            }
    }
}

#Preview {
    let container = try! PersistenceController.makeContainer(inMemory: true)
    let environment = AppEnvironment(container: container)
    let addressService = AddressService(repository: AddressRepository(modelContext: container.mainContext),
                                        client: environment.client, credentials: environment.credentials,
                                        writer: environment.writer)
    let addressStore = AddressStore(environment: environment, addressService: addressService,
                                    networkMonitor: NetworkMonitor())

    NetworkMonitorCheckView()
        .environment(addressStore)
        .environment(AppStore())
        .environment(WindowState(store: addressStore))
        .environment(AddressesViewModel())
        .environment(SettingsViewModel())
        .environment(MessagesViewModel())
        .environment(MessageDetailViewModel())
        .environmentObject(WebViewController())
        .environmentObject(IAPManager())
        .environmentObject(RemoteDataManager())
        .environmentObject(NetworkMonitor())
        .environment(\.isNetworkConnected, false)
        .modelContainer(container)
}
