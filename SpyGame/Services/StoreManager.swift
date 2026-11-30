import Foundation
import StoreKit
import UIKit

/// StoreKit 2: night pass, subscriptions and lifetime, plus decks unlocked by rewarded ads.
/// Products must exist in App Store Connect (see AppStore/in-app-purchases.md) and the
/// Paid Apps Agreement must be active, otherwise `products` stays empty and the UI shows
/// fallback prices with purchase buttons disabled.
@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    @Published private(set) var entitlements = Entitlements()
    @Published private(set) var products: [StoreProduct: Product] = [:]
    @Published private(set) var busy: StoreProduct?
    @Published private(set) var restoring = false
    @Published var lastError: String?

    private let defaults: UserDefaults
    private var updatesTask: Task<Void, Never>?
    @Published private(set) var adUnlocks: [String: TimeInterval] = [:]
    private static let subsCacheKey = "store.subscriptionExpiry"
    private static let adUnlocksKey = "store.adUnlocks"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let now = Date().timeIntervalSince1970
        var e = Entitlements()
        // Cached subscriptions (with expiry) so the UI is right instantly at launch; verified by refresh().
        let cache = defaults.dictionary(forKey: Self.subsCacheKey) as? [String: TimeInterval] ?? [:]
        e.owned = Entitlements.activeFromCache(cache, now: now)
        entitlements = e
        adUnlocks = (defaults.dictionary(forKey: Self.adUnlocksKey) as? [String: TimeInterval] ?? [:])
            .filter { $0.value > now }
    }

    func start() {
        guard AppFeatures.storeEnabled, updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update { await t.finish() }
                await self?.refreshEntitlements()
            }
        }
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    func loadProducts() async {
        do {
            let list = try await Product.products(for: StoreProduct.allCases.map(\.rawValue))
            var map: [StoreProduct: Product] = [:]
            for p in list { if let id = StoreProduct(rawValue: p.id) { map[id] = p } }
            products = map
        } catch {
            products = [:]
        }
    }

    func refreshEntitlements() async {
        let now = Date()
        var cache: [String: TimeInterval] = [:]
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil,
                  let product = StoreProduct(rawValue: t.productID) else { continue }
            let expiry = Entitlements.expiry(for: product, purchased: t.purchaseDate, expiration: t.expirationDate)
            if expiry > now {
                cache[t.productID] = max(cache[t.productID] ?? 0, expiry.timeIntervalSince1970)
            }
        }
        entitlements.owned = Entitlements.activeFromCache(cache, now: now.timeIntervalSince1970)
        defaults.set(cache, forKey: Self.subsCacheKey)
    }

    // MARK: - Queries

    func isUnlocked(_ d: Deck) -> Bool {
        !AppFeatures.storeEnabled || entitlements.isUnlocked(d)
            || AdUnlocks.isActive(adUnlocks, d, now: Date().timeIntervalSince1970)
    }

    /// Paid users (night pass, subscription, lifetime) never see ads.
    var showsAds: Bool { AppFeatures.storeEnabled && !entitlements.hasAccess }

    /// Called after the player finished watching a rewarded ad for a locked deck.
    func unlockWithAd(_ d: Deck) {
        adUnlocks = AdUnlocks.adding(d, to: adUnlocks, now: Date().timeIntervalSince1970)
        defaults.set(adUnlocks, forKey: Self.adUnlocksKey)
    }

    /// Locked decks right now (shown on the paywall: "12 decks locked").
    var lockedDeckCount: Int { Deck.allCases.filter { !isUnlocked($0) }.count }

    /// End of the active night pass, if that is the only thing owned.
    var nightPassEnds: Date? {
        guard entitlements.owned.contains(.nightPass),
              let t = (defaults.dictionary(forKey: Self.subsCacheKey) as? [String: TimeInterval])?[StoreProduct.nightPass.rawValue]
        else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    func price(_ p: StoreProduct) -> String { products[p]?.displayPrice ?? p.fallbackPrice }
    var storeAvailable: Bool { !products.isEmpty }
    var isWorking: Bool { busy != nil || restoring }

    // MARK: - Actions

    func buy(_ p: StoreProduct) async {
        guard let product = products[p] else {
            lastError = "store.unavailable"
            return
        }
        busy = p
        defer { busy = nil }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let t) = verification {
                    await t.finish()
                    await refreshEntitlements()
                }
            case .pending, .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            lastError = "store.failed"
        }
    }

    func restore() async {
        restoring = true
        defer { restoring = false }
        do { try await AppStore.sync() } catch { lastError = "store.failed" }
        await refreshEntitlements()
    }

    /// Apple's system sheet for subscription offer codes (free access codes for friends).
    func presentRedeemCode() {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene else { return }
        Task {
            try? await AppStore.presentOfferCodeRedeemSheet(in: scene)
            await refreshEntitlements()
        }
    }
}
