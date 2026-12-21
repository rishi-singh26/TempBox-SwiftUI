//
//  AddressStore.swift
//  TempBox
//
//  Created by Rishi Singh on 06/04/26.
//

import SwiftUI
import SwiftData
import Combine

@Observable
@MainActor
final class AddressStore {
    // MARK: - Navigation state
    var selectedAddress: Address? {
        willSet { selectedMessage = nil }
        didSet {
            guard let id = selectedAddress?.id, id != KUnifiedInboxId else { return }
            Task { await environment.realtime.prioritize(id) }
        }
    }
    var selectedMessage: Message? {
        didSet {
            if let msg = selectedMessage, !msg.isSeen {
                Task { await setSeen(true, message: msg) }
            }
        }
    }
    var showUnifiedInbox: Bool = false

    // MARK: - Fetch state
    var loadingCompleteMessage: Bool = false

    // MARK: - Error / notification
    var errorMessage: String?
    var showError: Bool = false

    // MARK: - Private
    private let environment: AppEnvironment
    private let addressService: any AddressServiceProtocol
    private let networkMonitor: NetworkMonitor
    private var cancellables = Set<AnyCancellable>()
    private var bootstrapTask: Task<Void, Never>?
    private var isSceneActive = true

    // MARK: - Init

    init(environment: AppEnvironment, addressService: any AddressServiceProtocol, networkMonitor: NetworkMonitor) {
        self.environment = environment
        self.addressService = addressService
        self.networkMonitor = networkMonitor
        networkMonitor.$isConnected
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.updateRealtime() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Lifecycle

    /// Call once the UI is up. Safe to call again.
    func start() async {
        if bootstrapTask == nil {
            bootstrapTask = Task { await environment.bootstrap() }
        }
        await updateRealtime()
    }

    func scenePhaseChanged(_ phase: ScenePhase) async {
        guard phase != .inactive else { return }
        isSceneActive = phase == .active
        await updateRealtime()
    }

    /// Call when the set of active addresses changes.
    func reconcile() async {
        await bootstrapTask?.value
        await environment.reconcile()
    }

    private func updateRealtime() async {
        guard let bootstrapTask else { return }
        await bootstrapTask.value
        if isSceneActive && networkMonitor.isConnected != false {
            await environment.startRealtime()
        } else {
            await environment.stopRealtime()
        }
    }

    // MARK: - Refresh

    func fetchAddresses() async {
        guard networkMonitor.isConnected != false else { return }
        await environment.reconcile()
        await environment.sync.syncAll(environment.liveAccountIds())
    }

    func fetchMessages(for address: Address) async {
        guard networkMonitor.isConnected != false else { return }
        await environment.sync.sync(address.id)
    }

    func isFetching(_ addressId: String) -> Bool {
        environment.status.sync[addressId] == .syncing
    }

    func fetchFailed(_ addressId: String) -> Bool {
        if case .failed = environment.status.sync[addressId] { return true }
        return false
    }

    /// Downloads the body of a message unless it is already stored.
    func fetchCompleteMessage(of message: Message) async {
        guard !message.isRemovedFromRemote else { return }
        loadingCompleteMessage = true
        defer { loadingCompleteMessage = false }
        do {
            try await environment.sync.ensureBody(remoteId: message.remoteId, accountId: message.addressId)
        } catch {
            print("AddressStore.fetchCompleteMessage error: \(error.localizedDescription)")
        }
    }

    // MARK: - Server accounts

    func fetchDomains() async throws -> [DomainDTO] {
        try await addressService.fetchDomains()
    }

    func signIn(address: String, password: String) async throws -> (AccountDTO, String) {
        try await addressService.signIn(address: address, password: password)
    }

    func register(address: String, password: String) async throws -> (AccountDTO, String) {
        try await addressService.register(address: address, password: password)
    }

    func registerRandom() async throws -> (AccountDTO, String, password: String) {
        try await addressService.registerRandom()
    }

    // MARK: - Address Mutations

    func addAddress(account: AccountDTO, token: String, password: String, name: String, folder: Folder?) async {
        await addressService.addAddress(account: account, token: token, password: password, name: name, folder: folder)
    }

    func loginAndSave(v1Address: ExportVersionOneAddress) async -> (Bool, String) {
        await addressService.loginAndSave(v1Address: v1Address)
    }

    func loginAndSave(v2Address: ExportVersionTwoAddress) async -> (Bool, String) {
        await addressService.loginAndSave(v2Address: v2Address)
    }

    func loginAndRestore(_ address: Address) async -> (Bool, String) {
        await addressService.loginAndRestore(address)
    }

    func updateAddress(_ address: Address) {
        addressService.updateAddress(address)
    }

    func deleteAddress(_ address: Address) async {
        addressService.deleteAddress(address)
    }

    /// Returns an error message (and keeps the address) when the server delete failed.
    @discardableResult
    func deleteAddressFromServer(_ address: Address) async -> String? {
        let id = address.id
        let error = await addressService.deleteAddressFromServer(address)
        if error == nil { clearSelectedMessage(ofAddress: id) }
        return error
    }

    func permanentlyDelete(_ address: Address) async {
        clearSelectedMessage(ofAddress: address.id)
        addressService.permanentlyDelete(address)
    }

    func toggleArchiveStatus(_ address: Address) async {
        await addressService.toggleArchiveStatus(address)
    }

    /// Its cached messages are about to be removed; a view must not keep holding one.
    private func clearSelectedMessage(ofAddress id: String) {
        if selectedMessage?.addressId == id { selectedMessage = nil }
    }

    // MARK: - Message Mutations

    func deleteMessage(message: Message) async {
        let (id, accountId, removed) = (message.remoteId, message.addressId, message.isRemovedFromRemote)
        if selectedMessage?.remoteId == id { selectedMessage = nil }
        await environment.actions.delete(remoteId: id, accountId: accountId, removedFromRemote: removed)
    }

    /// Toggles read/unread.
    func updateMessageSeenStatus(messageData: Message) async {
        await setSeen(!messageData.isSeen, message: messageData)
    }

    private func setSeen(_ seen: Bool, message: Message) async {
        await environment.actions.setSeen(seen, remoteId: message.remoteId, accountId: message.addressId,
                                          removedFromRemote: message.isRemovedFromRemote)
    }

    // MARK: - Downloads

    /// The raw .eml source.
    func downloadMessageResource(message: Message) async -> Data? {
        let path = message.body?.downloadPath ?? ""
        do {
            return try await environment.client.download(
                path: path.isEmpty ? "/messages/\(message.remoteId)/download" : path,
                accountId: message.addressId)
        } catch {
            print("AddressStore.downloadMessageResource error: \(error.localizedDescription)")
            return nil
        }
    }

    /// Downloads an attachment into the temporary directory.
    func downloadAttachment(_ attachment: AttachmentInfo, messageId: String, accountId: String) async throws -> AttachmentDownload {
        let data = try await environment.client.download(path: attachment.downloadPath, accountId: accountId)
        // The file name comes from the sender: never let it choose a directory.
        var name = (attachment.filename as NSString).lastPathComponent
        if name.isEmpty || name == "." || name == ".." { name = attachment.id }
        // Own folder per download, so attachments sharing a file name never overwrite each other.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appending(path: name)
        try data.write(to: fileURL)
        return AttachmentDownload(fileURL: fileURL, fileData: data, filename: attachment.filename,
                                  contentType: attachment.contentType, messageId: messageId,
                                  attachmentId: attachment.id)
    }

    // MARK: - Helpers

    func isAddressUnique(email: String) -> (Bool, Bool) {
        addressService.isAddressUnique(email: email)
    }

    /// The address's own image opt-out. The global setting is applied by the caller.
    func blocksRemoteImages(addressId id: String) -> Bool {
        let descriptor = FetchDescriptor<Address>(predicate: #Predicate { $0.id == id })
        let addresses = (try? environment.container.mainContext.fetch(descriptor)) ?? []
        return addresses.contains(where: \.blocksRemoteImages)
    }

    func updateMessageSelection(message: Message?) async {
        guard let message else { return }
        let id = message.addressId
        var descriptor = FetchDescriptor<Address>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        if let address = try? environment.container.mainContext.fetch(descriptor).first {
            selectedAddress = address
            selectedMessage = message
        }
    }

    func show(error message: String) {
        errorMessage = message
        showError = true
    }

    func clearError() {
        errorMessage = nil
        showError = false
    }
}
