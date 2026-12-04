import SwiftUI

/// Shown between rounds to free players, alternating with the Google interstitial
/// (owner's decision, Dec 2026). Offers only the night pass; "later" continues the game.
struct NightOfferView: View {
    @EnvironmentObject var store: StoreManager
    @EnvironmentObject var ads: AdsManager
    @Environment(\.t) var t

    var body: some View {
        ZStack {
            PitchBackground()
            VStack(spacing: 14) {
                Text("🌙").font(.system(size: 54))
                Text(t("offer.title"))
                    .font(Theme.display(26))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(t("offer.body"))
                    .font(Theme.body(16))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                PlanCard(product: .nightPass, badge: t("store.nightpass.group"))
                Button {
                    ads.offerPending = false
                } label: {
                    Text(t("offer.later")).frame(maxWidth: .infinity)
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(store.isWorking)
                .accessibilityIdentifier("offerLater")
            }
            .padding(20)
        }
        // Bought → close the offer and carry on playing (ads stop on their own).
        .onChange(of: store.entitlements.hasAccess) { has in
            if has { ads.offerPending = false }
        }
        .alert(t("store.failed"), isPresented: Binding(get: { store.lastError != nil },
                                                    set: { if !$0 { store.lastError = nil } })) {
            Button(t("common.close"), role: .cancel) { store.lastError = nil }
        } message: {
            Text(t(store.lastError ?? "store.failed"))
        }
        .interactiveDismissDisabled(store.isWorking)
    }
}
