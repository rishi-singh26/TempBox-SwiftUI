//
//  IAPManager.swift
//  TempBox
//
//  Created by Rishi Singh on 13/07/25.
//

import SwiftUI
import StoreKit

@MainActor
class IAPManager: ObservableObject {
    static let shared = IAPManager()

    @Published var availableProducts: [Product] = []
    @Published var isLoading: Bool = false

    @Published var loadProductsError: String? = nil
    @Published var purchaseError: String? = nil
    
    @AppStorage("hasTippedSmall") private(set) var hasTippedSmall: Bool = false
    @AppStorage("hasTippedMedium") private(set) var hasTippedMedium: Bool = false
    @AppStorage("hasTippedLarge") private(set) var hasTippedLarge: Bool = false
    @Published var hasTipped: Bool = false
    
    /// Replace with your actual product identifiers
    private let productIDs: [String] = [
        "com.rishi.TempMail.smallTip",
        "com.rishi.TempMail.mediumTip",
        "com.rishi.TempMail.largeTip2"
    ]
    
    private var hasInitialized = false

    /// Safe to call repeatedly (it runs from `onAppear`): only the first call does anything.
    func initialize() {
        guard !hasInitialized else { return }
        hasInitialized = true
        // Listen first so no transaction that arrives while loading is missed.
        Task { await listenForTransactionUpdates() }
        Task {
            await loadProducts()
            await refreshPurchaseStatus()
        }
    }

    func loadProducts() async {
        withAnimation {
            isLoading = true
        }
        defer {
            withAnimation {
                isLoading = false
            }
        }

        do {
            let products = try await Product.products(for: productIDs)
            
            availableProducts = products.sorted {
                guard let firstIndex = productIDs.firstIndex(of: $0.id), let secondIndex = productIDs.firstIndex(of: $1.id) else {
                    return false
                }
                return firstIndex < secondIndex
            }
        } catch {
            loadProductsError = "Failed to load products"
        }
    }

    func refreshPurchaseStatus() async {
        withAnimation {
            isLoading = true
        }
        defer {
            withAnimation {
                isLoading = false
            }
        }
        
        var unlockedIDs: [String] = []

        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               productIDs.contains(transaction.productID),
               transaction.revocationDate == nil {
                unlockedIDs.append(transaction.productID)
            }
        }

        applyEntitlements(unlockedIDs)
    }

    /// Tips are non-consumable: anything not entitled any more was refunded or revoked.
    func applyEntitlements(_ unlockedIDs: [String]) {
        for id in productIDs {
            updateTipStatus(for: id, status: unlockedIDs.contains(id))
        }
    }

    func purchase(product: Product) async {
        withAnimation {
            isLoading = true
        }
        defer {
            withAnimation {
                isLoading = false
            }
        }

        do {
            let result = try await product.purchase()

            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    updateTipStatus(for: transaction.productID, status: true)
                case .unverified(_, let error):
                    purchaseError = "Purchase failed: Could not verify transaction. \(error.localizedDescription)"
                }
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            purchaseError = "Purchase failed"
        }
    }

    private func listenForTransactionUpdates() async {
        for await result in Transaction.updates {
            if case .verified(let transaction) = result, productIDs.contains(transaction.productID) {
                await transaction.finish()
                updateTipStatus(for: transaction.productID, status: transaction.revocationDate == nil)
            }
        }
    }

    func product(for id: String) -> Product? {
        availableProducts.first(where: { $0.id == id })
    }
    
    // Tipped features
    func updateTipStatus(for productId: String, status: Bool) {
        if productId.lowercased().contains("small") {
            hasTippedSmall = status
        } else if productId.lowercased().contains("medium") {
            hasTippedMedium = status
        } else if productId.lowercased().contains("large") {
            hasTippedLarge = status
        } else {
            // Nothing
        }
        
        withAnimation {
            hasTipped = hasTippedSmall || hasTippedMedium || hasTippedLarge
        }
    }
    
#if DEBUG
    /// Clears the saved tip flags. They come back at the next purchase refresh if the Apple ID owns the tips.
    func resetTipFlags() {
        for id in productIDs { updateTipStatus(for: id, status: false) }
        for key in ["hasTippedSmall", "hasTippedMedium", "hasTippedLarge"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
#endif

    func updateUnlockedFeatures(for productIds: [String]) {
        productIds.forEach { updateTipStatus(for: $0, status: true) }
    }
    
    func getTipStatus(for productId: String) -> Bool {
        if productId.lowercased().contains("small") {
            hasTippedSmall
        } else if productId.lowercased().contains("medium") {
            hasTippedMedium
        } else if productId.lowercased().contains("large") {
            hasTippedLarge
        } else {
            false
        }
    }
    
    func getTipMessage(for productId: String) -> String {
        if productId.lowercased().contains("small") {
            "Thank You!"
        } else if productId.lowercased().contains("medium") {
            "Awesome!"
        } else if productId.lowercased().contains("large") {
            "You rock!"
        } else {
            ""
        }
    }
}
