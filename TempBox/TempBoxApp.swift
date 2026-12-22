//
//  TempBoxApp.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI
import SwiftData

@main
struct TempBoxApp: App {
    var sharedModelContainer: ModelContainer

    @Environment(\.openWindow) var openWindow
    @Environment(\.scenePhase) private var scenePhase

    // Shared by every window. Per-window state is created in `WindowRoot`.
    @State private var addressStore: AddressStore
    @State private var appStore = AppStore()
#if os(macOS)
    /// The single Settings window. On iOS each window has its own.
    @State private var settingsViewModel = SettingsViewModel()
#endif

    // NOT migrated — remain @StateObject / @EnvironmentObject
    @StateObject private var iapManager = IAPManager()
    @StateObject private var remoteDataManager = RemoteDataManager()
    @StateObject private var networkMonitor: NetworkMonitor

    init() {
        let container: ModelContainer
        do {
            // Unit tests are hosted in the app: never let them open or migrate the user's store.
            let isUnitTesting = NSClassFromString("XCTestCase") != nil
            container = try PersistenceController.makeContainer(inMemory: isUnitTesting)
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }

        self.sharedModelContainer = container

        // Build the dependency graph
        let monitor = NetworkMonitor()
        _networkMonitor = StateObject(wrappedValue: monitor)
        let environment = AppEnvironment(container: container)
        let addressRepo = AddressRepository(modelContext: container.mainContext)
        let addressService = AddressService(repository: addressRepo, client: environment.client,
                                            credentials: environment.credentials, writer: environment.writer)

        _addressStore = State(initialValue: AddressStore(environment: environment, addressService: addressService,
                                                         networkMonitor: monitor))
    }

    var body: some Scene {
        WindowGroup {
            WindowRoot(store: addressStore)
                .environment(addressStore)
                .environment(appStore)
                .environment(\.isNetworkConnected, networkMonitor.isConnected)
                .environment(\.connectionType, networkMonitor.connectionType)
                // Not migrated
                .environmentObject(iapManager)
                .environmentObject(remoteDataManager)
        }
        .modelContainer(sharedModelContainer)
        .onChange(of: scenePhase) { _, phase in
            Task { await addressStore.scenePhaseChanged(phase) }
        }
#if os(macOS)
        .commands {
            SidebarCommands()
            EmailCommands()
            CommandGroup(replacing: .appSettings) {
                Button(action: {
                    openWindow(id: "settings")
                }, label: {
                    Text("Settings")
                })
                .keyboardShortcut(",", modifiers: [.command])
            }
        }
#endif

#if os(macOS)
        Window("Settings", id: "settings") {
            SettingsView()
                .environment(addressStore)
                .environment(appStore)
                .environment(settingsViewModel)
                .environmentObject(remoteDataManager)
                .environmentObject(iapManager)
        }
        .defaultSize(width: 700, height: 400)
        .windowResizability(.contentSize)
        .windowStyle(.titleBar)
        .modelContainer(sharedModelContainer)

        // One email per window. Opening the same email again brings its window forward.
        WindowGroup("Message", id: MessageWindowValue.windowId, for: MessageWindowValue.self) { $value in
            if let value {
                MessageWindowRoot(value: value, store: addressStore)
                    .environment(addressStore)
                    .environment(appStore)
                    .environment(\.isNetworkConnected, networkMonitor.isConnected)
                    .environment(\.connectionType, networkMonitor.connectionType)
                    .environmentObject(iapManager)
                    .environmentObject(remoteDataManager)
            }
        }
        .defaultSize(width: 760, height: 700)
        .modelContainer(sharedModelContainer)
#endif
    }
}

/// Owns everything that must differ from one window to another.
struct WindowRoot: View {
    @State private var windowState: WindowState
    @State private var addressesViewModel = AddressesViewModel()
    @State private var messagesViewModel = MessagesViewModel()
    @State private var messageDetailViewModel = MessageDetailViewModel()
#if os(iOS)
    @State private var settingsViewModel = SettingsViewModel()
#endif
    @StateObject private var webViewController = WebViewController()

    init(store: AddressStore) {
        _windowState = State(initialValue: WindowState(store: store))
    }

    var body: some View {
        RootView()
            .environment(windowState)
            .environment(addressesViewModel)
            .environment(messagesViewModel)
            .environment(messageDetailViewModel)
#if os(iOS)
            .environment(settingsViewModel)
#endif
            .environmentObject(webViewController)
#if os(macOS)
            .focusedSceneObject(webViewController)
#endif
    }
}

#if os(macOS)
/// Find and zoom for the email in the front window.
struct EmailCommands: Commands {
    @FocusedObject private var web: WebViewController?

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find in Email…") { web?.showFind() }
                .keyboardShortcut("f")
                .disabled(web?.hasDocument != true)
            Button("Find Next") { web?.find() }
                .keyboardShortcut("g")
                .disabled(web?.isFindVisible != true)
            Button("Find Previous") { web?.find(forward: false) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(web?.isFindVisible != true)
        }
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { web?.zoom(by: 0.1) }
                .keyboardShortcut("+")
                .disabled(web?.hasDocument != true)
            Button("Zoom Out") { web?.zoom(by: -0.1) }
                .keyboardShortcut("-")
                .disabled(web?.hasDocument != true)
            Button("Actual Size") { web?.resetZoom() }
                .keyboardShortcut("0")
                .disabled(web?.hasDocument != true)
        }
    }
}
#endif

struct RootView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(AddressStore.self) private var addressStore
    @Query(filter: #Predicate<Address> { !$0.isArchived && !$0.isDeleted })
    private var activeAddresses: [Address]
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var iapManager: IAPManager
    @EnvironmentObject private var remoteDataManager: RemoteDataManager

    var body: some View {
        NetworkMonitorCheckView()
            .accentColor(appStore.accentColor(colorScheme: colorScheme))
            .onAppear(perform: iapManager.initialize)
            .onAppear(perform: remoteDataManager.getRemoteData)
            .task { await addressStore.start() }
            // Covers addresses added, archived or deleted here or through iCloud.
            .onChange(of: Set(activeAddresses.map(\.id))) {
                Task { await addressStore.reconcile() }
            }
    }
}
