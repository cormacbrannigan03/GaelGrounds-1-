import SwiftUI
import GoogleMobileAds
import UserMessagingPlatform

/// Presents the "watch a video, unlock 1 more match today" flow using a
/// real Google AdMob rewarded ad.
struct RewardAdView: View {
    /// Called once the reward is earned (AdMob's reward-earned callback fired).
    var onCompleted: () -> Void
    /// Called if the user backs out, the ad fails to load, or is dismissed
    /// before the reward is earned -- a rewarded ad grants nothing in that case.
    var onCancel: () -> Void

    /// Google's official sample rewarded ad unit -- always serves a test ad,
    /// regardless of AdMob account config. Used for DEBUG builds (Xcode
    /// runs on simulator/unregistered devices) so testing never risks the
    /// AdMob account being flagged for invalid traffic. Release builds
    /// (TestFlight/App Store) use the real ad unit.
    #if DEBUG
    private static let adUnitID = "ca-app-pub-3940256099942544/1712485313"
    #else
    private static let adUnitID = "ca-app-pub-9676786622570370/5265583700"
    #endif

    @State private var coordinator = Coordinator()
    @State private var state: LoadState = .loading
    @State private var errorMessage: String?

    private enum LoadState {
        case loading
        case ready
        case presenting
        case failed
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.brandGold)

            switch state {
            case .loading:
                Text("Loading ad…")
                    .font(.title3.bold())
                ProgressView()
            case .ready, .presenting:
                Text("Watching ad…")
                    .font(.title3.bold())
                Text("Unlocks 1 extra match once this finishes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ProgressView()
            case .failed:
                Text("Ad unavailable")
                    .font(.title3.bold())
                Text(errorMessage ?? "Couldn't load an ad right now. Please try again later.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            Spacer()

            Button("Cancel") {
                onCancel()
            }
            .buttonStyle(.bordered)
            .tint(.secondary)
        }
        .padding()
        .task {
            await loadAndPresent()
        }
    }

    @MainActor
    private func loadAndPresent() async {
        coordinator.onReward = {
            state = .presenting
        }
        coordinator.onDismissed = { earnedReward in
            coordinator.rewardedAd = nil
            if earnedReward {
                onCompleted()
            } else {
                onCancel()
            }
        }

        // GDPR/ePrivacy: ask EEA/UK users for consent (Google UMP) before the
        // ads SDK starts or requests anything. Outside the EEA, or once a
        // choice has been made, this returns immediately with no UI.
        if let vc = Self.topMostViewController() {
            await AdConsent.gather(from: vc)
        }
        guard AdConsent.canRequestAds else {
            state = .failed
            errorMessage = "Ads can't be shown until an ad privacy choice has been made. Please try again."
            return
        }
        AdConsent.startAdsSDKIfNeeded()

        do {
            let request = Request()
            let ad = try await RewardedAd.load(with: Self.adUnitID, request: request)
            // Keep a strong reference for the whole presentation -- a local
            // let would be released as soon as this function returns, and
            // the dismiss/reward callbacks would then never arrive.
            coordinator.rewardedAd = ad
            state = .ready
            guard let presentingVC = Self.topMostViewController() else {
                coordinator.rewardedAd = nil
                state = .failed
                errorMessage = "Couldn't present the ad right now."
                return
            }

            ad.fullScreenContentDelegate = coordinator
            ad.present(from: presentingVC) {
                coordinator.earnedReward = true
                coordinator.onReward?()
            }
        } catch {
            state = .failed
            errorMessage = "Couldn't load an ad right now. Please try again later."
        }
    }

    /// AdMob must present from the topmost already-presented view controller.
    /// This view is itself shown inside a `.fullScreenCover`, so the window's
    /// `rootViewController` already has a presented VC on top of it -- handing
    /// that straight to AdMob silently fails to present. Walk the
    /// `presentedViewController` chain to find the real top of the stack.
    @MainActor
    static func topMostViewController() -> UIViewController? {
        guard var top = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow })
            .first?.rootViewController
        else { return nil }

        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}

/// Bridges AdMob's delegate-based dismissal callback back into SwiftUI state.
private final class Coordinator: NSObject, FullScreenContentDelegate {
    var rewardedAd: RewardedAd?
    var earnedReward = false
    var onReward: (() -> Void)?
    var onDismissed: ((_ earnedReward: Bool) -> Void)?

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        onDismissed?(false)
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        onDismissed?(earnedReward)
    }
}

/// Google User Messaging Platform (UMP) consent, required by Google's EU
/// User Consent Policy before serving AdMob ads to users in the EEA/UK.
/// The consent message itself is configured in the AdMob console under
/// Privacy & messaging; until one is published there, UMP reports consent
/// as not required and every call here is a silent no-op.
@MainActor
enum AdConsent {
    private static var sdkStarted = false

    /// Refreshes consent status and shows the consent form if this user
    /// still needs to make a choice. Errors are non-fatal: `canRequestAds`
    /// still reflects any choice made on an earlier launch.
    static func gather(from viewController: UIViewController) async {
        let parameters = RequestParameters()
        let updateError: Error? = await withCheckedContinuation { continuation in
            ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { error in
                continuation.resume(returning: error)
            }
        }
        if let updateError {
            print("UMP consent info update failed: \(updateError)")
            return
        }
        do {
            try await ConsentForm.loadAndPresentIfRequired(from: viewController)
        } catch {
            print("UMP consent form failed: \(error)")
        }
    }

    static var canRequestAds: Bool {
        ConsentInformation.shared.canRequestAds
    }

    /// Google requires a way to revisit the ad consent choice whenever
    /// UMP says one is required.
    static var privacyOptionsRequired: Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    static func presentPrivacyOptions() async {
        guard let vc = RewardAdView.topMostViewController() else { return }
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: vc)
        } catch {
            print("UMP privacy options form failed: \(error)")
        }
    }

    /// The ads SDK is only started once consent allows ad requests, rather
    /// than at app launch, so nothing ad-related touches the device for
    /// users who never open the reward flow.
    static func startAdsSDKIfNeeded() {
        guard !sdkStarted else { return }
        sdkStarted = true
        MobileAds.shared.start(completionHandler: nil)
    }
}
