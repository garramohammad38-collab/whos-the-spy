import SwiftUI
import UIKit
import AppTrackingTransparency
import GoogleMobileAds

/// Google AdMob: rewarded ad on locked decks, interstitial between rounds, banner on Home.
/// Paid users (night pass, subscription, lifetime) never see ads — callers check `StoreManager.showsAds`.
@MainActor
final class AdsManager: NSObject, ObservableObject {
    static let shared = AdsManager()

    /// AdMob app: ca-app-pub-2654146296061226~9100711265 (set as GADApplicationIdentifier in project.yml).
    enum Unit {
        #if DEBUG
        // Google's official test units, so debug builds never show real ads.
        static let rewarded = "ca-app-pub-3940256099942544/1712485313"
        static let interstitial = "ca-app-pub-3940256099942544/4411468910"
        static let banner = "ca-app-pub-3940256099942544/2934735716"
        #else
        static let rewarded = "ca-app-pub-2654146296061226/8201407616"      // unlock_deck
        static let interstitial = "ca-app-pub-2654146296061226/9671556909"  // between_rounds
        static let banner = "ca-app-pub-2654146296061226/2869189882"        // home
        #endif
    }

    /// A break (night-pass offer or interstitial) every this many finished rounds (never mid-round).
    /// Owner's decision (Dec 2026): breaks alternate — offer, then Google ad, then offer…
    static let interstitialEvery = 2

    /// "Watch an ad to unlock a locked deck for an hour". Off — owner's decision (Dec 2026):
    /// ads are only for the free decks; locked decks open only by paying.
    static let rewardedUnlockEnabled = false

    @Published private(set) var rewardedReady = false
    @Published private(set) var started = false
    /// True while the night-pass offer sheet should be on screen (between rounds).
    @Published var offerPending = false

    /// Off for UI tests / screenshots.
    var enabled = !ProcessInfo.processInfo.arguments.contains("-uiTesting")

    private var interstitial: InterstitialAd?
    private var rewarded: RewardedAd?
    private var roundsSinceAd = 0
    private var afterInterstitial: (() -> Void)?
    private var afterOffer: (() -> Void)?
    /// Next break shows the night-pass offer (first break) — flips after each offer / ad.
    private var offerNext = true
    private var afterRewarded: ((Bool) -> Void)?
    private var earnedReward = false

    /// Asks for tracking permission (Apple's ATT prompt) once, then starts the SDK and preloads ads.
    func start() {
        guard enabled, !started else { return }
        started = true
        Task { @MainActor in
            // The ATT prompt only shows while the app is active; give the first screen a moment.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
                _ = await ATTrackingManager.requestTrackingAuthorization()
            }
            _ = await MobileAds.shared.start()
            await loadInterstitial()
            if Self.rewardedUnlockEnabled { await loadRewarded() }
        }
    }

    // MARK: - Interstitial (between rounds)

    /// Call when a round's result screen is left. Every `interstitialEvery` rounds there is a break that
    /// alternates between the night-pass offer and a Google interstitial; then `then` runs.
    /// `canOffer` is false when the store has no products (offer would have no working buy button).
    func roundFinished(showAds: Bool, canOffer: Bool = true, then: @escaping () -> Void) {
        guard enabled, showAds else { then(); return }
        roundsSinceAd += 1
        guard roundsSinceAd >= Self.interstitialEvery else { then(); return }
        if offerNext && canOffer {
            roundsSinceAd = 0
            offerNext = false
            afterOffer = then
            offerPending = true
            return
        }
        guard let ad = interstitial, let root = Self.topViewController() else {
            then(); return
        }
        roundsSinceAd = 0
        offerNext = true
        afterInterstitial = then
        interstitial = nil
        ad.present(from: root)
    }

    /// Called when the offer sheet closes (bought or "later"): continues to the next round / home.
    func finishOffer() {
        offerPending = false
        let then = afterOffer
        afterOffer = nil
        then?()
    }

    private func loadInterstitial() async {
        do {
            let ad = try await InterstitialAd.load(with: Unit.interstitial, request: Request())
            ad.fullScreenContentDelegate = self
            interstitial = ad
        } catch {
            interstitial = nil
        }
    }

    // MARK: - Rewarded (unlock a deck for an hour)

    /// Shows the rewarded ad. `done(true)` only if the player watched it to the end.
    func showRewarded(done: @escaping (Bool) -> Void) {
        guard enabled, let ad = rewarded, let root = Self.topViewController() else { done(false); return }
        rewarded = nil
        rewardedReady = false
        earnedReward = false
        afterRewarded = done
        ad.present(from: root) { [weak self] in
            Task { @MainActor in self?.earnedReward = true }
        }
    }

    private func loadRewarded() async {
        do {
            let ad = try await RewardedAd.load(with: Unit.rewarded, request: Request())
            ad.fullScreenContentDelegate = self
            rewarded = ad
            rewardedReady = true
        } catch {
            rewarded = nil
            rewardedReady = false
        }
    }

    // MARK: - Helpers

    static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ??
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    private func finishFullScreen(_ ad: FullScreenPresentingAd) {
        if ad is RewardedAd {
            let done = afterRewarded
            afterRewarded = nil
            done?(earnedReward)
            Task { await loadRewarded() }
        } else {
            let then = afterInterstitial
            afterInterstitial = nil
            then?()
            Task { await loadInterstitial() }
        }
    }
}

extension AdsManager: FullScreenContentDelegate {
    nonisolated func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in self.finishFullScreen(ad) }
    }

    nonisolated func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        Task { @MainActor in self.finishFullScreen(ad) }
    }
}

/// Standard 320x50 banner for the Home screen.
struct BannerAdView: UIViewRepresentable {
    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: adSizeFor(cgSize: CGSize(width: 320, height: 50)))
        banner.adUnitID = AdsManager.Unit.banner
        banner.rootViewController = AdsManager.topViewController()
        banner.load(Request())
        return banner
    }

    func updateUIView(_ uiView: BannerView, context: Context) {}
}
