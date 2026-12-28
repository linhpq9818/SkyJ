import Foundation
import StoreKit
import Observation

@MainActor @Observable
final class SubscriptionModel {
    private let identifiers: Set<String>
    private(set) var products: [Product] = []
    private(set) var entitlements: Set<String> = []
    private(set) var loading = false
    private(set) var message: String?
    private(set) var pending = false
    private var updates: Task<Void, Never>?
    var configured: Bool { !identifiers.isEmpty }
    /// Monetization rules are intentionally unrestricted until the owner defines feature access.
    var accessAllowed: Bool { true }
    init(bundle: Bundle = .main) {
        identifiers = Set((bundle.object(forInfoDictionaryKey: "SkyExplorerProductIdentifiers") as? [String] ?? []).filter { !$0.isEmpty })
    }
    func start() {
        guard configured, updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, !Task.isCancelled else { return }
                if case .verified(let transaction) = result, self.identifiers.contains(transaction.productID) {
                    await self.refreshEntitlements()
                    await transaction.finish()
                }
            }
        }
    }
    func stop() { updates?.cancel(); updates = nil }
    func load() async {
        loading = true; message = nil
        defer { loading = false }
        guard configured else { return }
        do {
            products = try await Product.products(for: identifiers).sorted { $0.price < $1.price }
            await refreshEntitlements()
        } catch { message = error.localizedDescription }
    }
    func refreshEntitlements() async {
        guard configured else { entitlements = []; return }
        var active = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               identifiers.contains(transaction.productID), transaction.revocationDate == nil,
               !transaction.isUpgraded, transaction.expirationDate.map({ $0 > Date() }) ?? true {
                active.insert(transaction.productID)
            }
        }
        entitlements = active
    }
    func purchase(_ product: Product) async {
        guard identifiers.contains(product.id), !loading else { return }
        loading = true; message = nil; pending = false
        defer { loading = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let transaction) = result else {
                    message = String(localized: "Transaction verification failed"); return
                }
                await refreshEntitlements()
                await transaction.finish()
                message = String(localized: "Purchase verified")
            case .pending: pending = true; message = String(localized: "Purchase pending approval")
            case .userCancelled: message = String(localized: "Purchase cancelled")
            @unknown default: message = String(localized: "Purchase status unavailable")
            }
        } catch { message = error.localizedDescription }
    }
    func restore() async {
        guard !loading else { return }
        loading = true; message = nil
        defer { loading = false }
        do { try await AppStore.sync(); await refreshEntitlements(); message = String(localized: "Purchases restored") }
        catch { message = error.localizedDescription }
    }
}
