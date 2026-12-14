//
//  AddressServiceProtocol.swift
//  TempBox
//
//  Created by Rishi Singh on 06/04/26.
//

import Foundation

@MainActor
protocol AddressServiceProtocol {
    func fetchDomains() async throws -> [DomainDTO]
    /// Logs in and returns the account with its token.
    func signIn(address: String, password: String) async throws -> (AccountDTO, String)
    /// Creates the account on the server, then logs in.
    func register(address: String, password: String) async throws -> (AccountDTO, String)
    /// Registers a random address on the first public domain.
    func registerRandom() async throws -> (AccountDTO, String, password: String)
    /// Returns all non-deleted addresses from local storage.
    func fetchAll() -> [Address]
    /// Checks whether the given email is unique. Returns (isUnique, isArchived).
    func isAddressUnique(email: String) -> (Bool, Bool)
    /// Creates and saves a new address from a freshly authenticated account.
    func addAddress(account: AccountDTO, token: String, password: String, name: String, folder: Folder?) async
    /// Authenticates and saves an address imported from a V1 export file.
    func loginAndSave(v1Address: ExportVersionOneAddress) async -> (Bool, String)
    /// Authenticates and saves an address imported from a V2 export file.
    func loginAndSave(v2Address: ExportVersionTwoAddress) async -> (Bool, String)
    /// Re-authenticates a soft-deleted / archived address and un-archives it.
    func loginAndRestore(_ address: Address) async -> (Bool, String)
    /// Persists non-relational edits to an address (e.g. name change).
    func updateAddress(_ address: Address)
    /// Soft-deletes an address (sets isDeleted = true).
    func deleteAddress(_ address: Address)
    /// Deletes the account on the server, then hard-deletes locally.
    /// Returns an error message and keeps the address if the server could not be reached.
    func deleteAddressFromServer(_ address: Address) async -> String?
    /// Hard-deletes an address from local storage.
    func permanentlyDelete(_ address: Address)
    /// Toggles the archived status of an address and removes it from any folder.
    func toggleArchiveStatus(_ address: Address) async
}
