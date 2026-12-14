//
//  AddressService.swift
//  TempBox
//
//  Created by Rishi Singh on 06/04/26.
//

import Foundation

@MainActor
final class AddressService: AddressServiceProtocol {
    private let repository: any AddressRepositoryProtocol
    private let client: MailTMClient
    private let credentials: CredentialStore
    private let writer: MailboxWriter

    init(repository: any AddressRepositoryProtocol, client: MailTMClient,
         credentials: CredentialStore, writer: MailboxWriter) {
        self.repository = repository
        self.client = client
        self.credentials = credentials
        self.writer = writer
    }

    // MARK: - Server accounts

    func fetchDomains() async throws -> [DomainDTO] {
        try await client.domains().members
    }

    /// Logs in and returns the account with its token.
    func signIn(address: String, password: String) async throws -> (AccountDTO, String) {
        let token = try await client.token(address: address, password: password)
        await credentials.upsert(AccountCredentials(accountId: token.id, address: address,
                                                    password: password, token: token.token))
        return (try await client.account(token.id), token.token)
    }

    /// Creates the account on the server, then logs in.
    func register(address: String, password: String) async throws -> (AccountDTO, String) {
        _ = try await client.createAccount(address: address, password: password)
        return try await signIn(address: address, password: password)
    }

    func registerRandom() async throws -> (AccountDTO, String, password: String) {
        guard let domain = try await fetchDomains().first(where: { $0.isActive && !$0.isPrivate }) else {
            throw MailTMError.notFound
        }
        let password = String.generatePassword(of: 12, useUpperCase: true, useNumbers: true, useSpecialCharacters: true)
        let (account, token) = try await register(address: "\(String.generateUsername())@\(domain.domain)",
                                                  password: password)
        return (account, token, password)
    }

    // MARK: - Read

    func fetchAll() -> [Address] {
        repository.fetchAll()
    }

    func isAddressUnique(email: String) -> (Bool, Bool) {
        let addresses = repository.fetchAll()
        let match = addresses.first { $0.address == email }
        return (match == nil, match?.isArchived ?? false)
    }

    // MARK: - Create

    func addAddress(account: AccountDTO, token: String, password: String, name: String, folder: Folder?) async {
        let newAddress = Address(
            id: account.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name,
            address: account.address,
            quota: account.quota,
            used: account.used,
            createdAt: account.createdAt,
            updatedAt: account.updatedAt,
            token: token,
            password: password,
            folder: folder
        )
        if let folder = folder {
            var addresses = folder.addresses ?? []
            addresses.append(newAddress)
            folder.addresses = Array(Set(addresses))
        }
        repository.insert(newAddress)
        repository.save()
    }

    /// An address already in the library (active or archived) under the same id or email.
    private func existingAddress(id: String, email: String) -> Address? {
        repository.fetchAll().first { $0.id == id || $0.address == email }
    }

    func loginAndSave(v1Address: ExportVersionOneAddress) async -> (Bool, String) {
        if existingAddress(id: v1Address.id, email: v1Address.authenticatedUser.account.address) != nil {
            return (false, "This address already exists.")
        }
        let newAddress = Address(
            id: v1Address.id,
            name: v1Address.addressName,
            address: v1Address.authenticatedUser.account.address,
            quota: v1Address.authenticatedUser.account.quota,
            used: v1Address.authenticatedUser.account.used,
            createdAt: v1Address.authenticatedUser.account.createdAt.validateAndToDate() ?? Date.now,
            updatedAt: v1Address.authenticatedUser.account.updatedAt.validateAndToDate() ?? Date.now,
            token: v1Address.authenticatedUser.token,
            password: v1Address.password
        )
        do {
            let tokenData = try await client.token(
                address: v1Address.authenticatedUser.account.address,
                password: v1Address.password
            )
            newAddress.id = tokenData.id          // the server's account id is authoritative
            newAddress.token = tokenData.token
            repository.insert(newAddress)
            repository.save()
            return (true, "Success")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func loginAndSave(v2Address: ExportVersionTwoAddress) async -> (Bool, String) {
        if existingAddress(id: v2Address.id, email: v2Address.email) != nil {
            return (false, "This address already exists.")
        }
        let newAddress = Address(
            id: v2Address.id,
            name: v2Address.addressName,
            address: v2Address.email,
            quota: 0,
            used: 0,
            isArchived: v2Address.archived == "Yes",
            createdAt: v2Address.createdAtDate,
            updatedAt: v2Address.createdAtDate,
            token: "",
            password: v2Address.password
        )
        do {
            let (accountData, token) = try await signIn(address: v2Address.email, password: v2Address.password)
            newAddress.id = accountData.id        // the server's account id is authoritative
            newAddress.token = token
            newAddress.quota = accountData.quota
            newAddress.used = accountData.used
            newAddress.createdAt = accountData.createdAt
            newAddress.updatedAt = accountData.updatedAt
            repository.insert(newAddress)
            repository.save()
            return (true, "Success")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Update

    func loginAndRestore(_ address: Address) async -> (Bool, String) {
        do {
            let tokenData = try await client.token(address: address.address, password: address.password)
            address.token = tokenData.token
            await toggleArchiveStatus(address)
            return (true, "Success")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func updateAddress(_ address: Address) {
        address.updatedAt = Date.now
        repository.save()
    }

    func toggleArchiveStatus(_ address: Address) async {
        address.isArchived.toggle()
        address.folder = nil
        address.updatedAt = Date.now
        repository.save()
    }

    // MARK: - Delete

    func deleteAddress(_ address: Address) {
        address.isDeleted = true
        address.updatedAt = Date.now
        repository.save()
    }

    func deleteAddressFromServer(_ address: Address) async -> String? {
        guard let token = address.token, !token.isEmpty else {
            permanentlyDelete(address)
            return nil
        }
        await credentials.upsert(AccountCredentials(accountId: address.id, address: address.address,
                                                    password: address.password, token: token))
        do {
            try await client.deleteAccount(address.id)
        } catch MailTMError.notFound, MailTMError.unauthorized {
            // Already gone, or the credentials no longer work: nothing more we can do remotely.
        } catch {
            // Keep the address (and its credentials) so the user can retry.
            return error.localizedDescription
        }
        permanentlyDelete(address)
        return nil
    }

    func permanentlyDelete(_ address: Address) {
        let accountId = address.id
        repository.delete(address)
        repository.save()
        Task {
            await credentials.remove(accountId: accountId)
            try? await writer.deleteAll(addressId: accountId)
        }
    }
}
