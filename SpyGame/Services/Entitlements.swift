import Foundation

/// What can be bought. Same IDs must exist in App Store Connect (see AppStore/in-app-purchases.md).
/// - nightPass: non-renewing subscription, unlocks everything for 24 hours ("باقة السهرة").
/// - weekly / monthly: auto-renewable subscriptions (group "Spy Plus"), no free trial.
/// - lifetime: non-consumable, unlocks everything forever.
/// Owner's decision (Nov 2026): night pass + weekly + monthly + lifetime.
enum StoreProduct: String, CaseIterable, Identifiable {
    case nightPass = "com.garra.whosthespy.nightpass"
    case weekly = "com.garra.whosthespy.plus.weekly"
    case monthly = "com.garra.whosthespy.plus.monthly"
    case lifetime = "com.garra.whosthespy.plus.lifetime"

    var id: String { rawValue }

    var key: String {
        switch self {
        case .nightPass: return "nightpass"
        case .weekly: return "weekly"
        case .monthly: return "monthly"
        case .lifetime: return "lifetime"
        }
    }

    var isAutoRenewing: Bool { self == .weekly || self == .monthly }

    /// Shown when the App Store can't be reached (real prices come from App Store Connect).
    var fallbackPrice: String {
        switch self {
        case .nightPass: return "₪5.99"
        case .weekly: return "₪9.99"
        case .monthly: return "₪12.90"
        case .lifetime: return "₪59"
        }
    }

    static let nightPassDuration: TimeInterval = 24 * 3600
}

extension Deck {
    /// Always free: Places (the classic spy deck) and Animals.
    static let freeTier: Set<Deck> = [.places, .animals]
    var isFreeTier: Bool { Self.freeTier.contains(self) }
}

/// Pure unlock rules (unit-tested). No StoreKit here.
struct Entitlements: Equatable {
    var owned: Set<StoreProduct> = []

    /// Any paid access right now (night pass, subscription or lifetime). Paid users see no ads.
    var hasAccess: Bool { !owned.isEmpty }
    var isSubscribed: Bool { owned.contains(where: \.isAutoRenewing) }
    var hasLifetime: Bool { owned.contains(.lifetime) }
    var hasOnlyNightPass: Bool { owned == [.nightPass] }

    func isUnlocked(_ d: Deck) -> Bool { d.isFreeTier || hasAccess }

    /// Products from a cached [productID: expiry] map that are still valid at `now`.
    static func activeFromCache(_ cache: [String: TimeInterval], now: TimeInterval) -> Set<StoreProduct> {
        Set(cache.compactMap { id, expiry in expiry > now ? StoreProduct(rawValue: id) : nil })
    }

    /// When a purchase stops giving access.
    static func expiry(for p: StoreProduct, purchased: Date, expiration: Date?) -> Date {
        switch p {
        case .nightPass: return purchased.addingTimeInterval(StoreProduct.nightPassDuration)
        case .lifetime: return .distantFuture
        case .weekly, .monthly: return expiration ?? Date().addingTimeInterval(3600)
        }
    }
}

/// Decks unlocked for a while by watching a rewarded ad. Pure rules (unit-tested).
enum AdUnlocks {
    static let duration: TimeInterval = 3600

    static func isActive(_ map: [String: TimeInterval], _ d: Deck, now: TimeInterval) -> Bool {
        (map[d.rawValue] ?? 0) > now
    }

    static func adding(_ d: Deck, to map: [String: TimeInterval], now: TimeInterval) -> [String: TimeInterval] {
        var m = map.filter { $0.value > now }
        m[d.rawValue] = now + duration
        return m
    }
}
