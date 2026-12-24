#if !arch(arm64)
import LoomCore; import LoomUI; import PlatformServices
import Foundation

final class WalletDiamondHeroView {
    let animationView = LottiePlayerView(frame: NSZeroRect)
    private var didStartAnimation = false
    private var size = CGSize.zero
    private var isActive = false
    private var playable = false

    init() {
        animationView.setAccessibilityElement(false)
    }

    func layout(_ size: CGSize) {
        self.size = size
        activate()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        activate()
        updateAnimation()
    }

    private func activate() {
        guard !isActive, size.width > 0, size.height > 0 else { return }
        isActive = true
        updateAnimation()
    }

    func replay() {
        animationView.playAgain()
    }

    private func updateAnimation() {
        guard isActive, playable else {
            animationView.set(nil)
            didStartAnimation = false
            return
        }
        guard !didStartAnimation, let url = Bundle.main.url(forResource: "wallet_diamond", withExtension: "tgs"), let data = try? Data(contentsOf: url) else {
            return
        }
        didStartAnimation = true
        animationView.set(LottieAnimation(compressed: data, key: .init(key: .bundle("wallet_diamond"), size: size), cachePurpose: .none, playPolicy: .onceEnd, maximumFps: 60))
    }
}
#endif
