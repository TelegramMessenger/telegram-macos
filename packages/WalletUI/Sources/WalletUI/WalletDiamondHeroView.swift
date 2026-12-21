import QuartzCore
import LoomAppKit
import SceneEffects

final class WalletDiamondHeroView {
    #if arch(arm64)
    let diamondView = InteractiveDiamondView(frame: NSZeroRect)
    private var released = false
    private var liveDiamond: InteractiveDiamondView? { released ? nil : diamondView }
    #else
    let animationView = LottiePlayerView(frame: NSZeroRect)
    private var didStartAnimation = false
    #endif
    private var size = CGSize.zero
    private var isActive = false
    private var playable = false
    var isDark = false
    var diamondWidth: CGFloat = 0

    init() {
        #if arch(arm64)
        diamondView.slot.view.setAccessibilityElement(false)
        #else
        animationView.setAccessibilityElement(false)
        #endif
    }

    func layout(_ size: CGSize) {
        self.size = size
        activate()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        activate()
        #if !arch(arm64)
        updateAnimation()
        #endif
    }

    private func activate() {
        guard !isActive, size.width > 0, size.height > 0 else { return }
        isActive = true
        #if arch(arm64)
        liveDiamond?.update(size: size, diamondWidth: diamondWidth, isVisible: true, lightBackground: !isDark, animationMode: .lottie(loop: false), animateOnAppear: true)
        #else
        updateAnimation()
        #endif
    }

    func spin(_ velocity: Double, decay: Double) {
        #if arch(arm64)
        diamondView.spin(Float(velocity), decay: Float(decay))
        #endif
    }

    func replay() {
        #if arch(arm64)
        guard let diamond = liveDiamond, !diamond.isPlaying else { return }
        diamond.playOnce()
        #else
        animationView.playAgain()
        #endif
    }

    #if arch(arm64)
    @available(macOS 10.15, *)
    func takeTransferDiamond() -> WalletSendTransferAnimationSource? {
        guard isActive, let diamond = liveDiamond,
              let source = WalletSendTransferAnimationSource.capture(diamond: diamond, width: diamondWidth) else {
            return nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        released = true
        diamond.prepareForWalletTransfer()
        return source
    }
    #else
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
    #endif
}
