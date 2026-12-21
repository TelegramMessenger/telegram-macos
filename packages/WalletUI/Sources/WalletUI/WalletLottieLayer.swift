import QuartzCore
import LoomCore
import LoomUI
import LottiePlayer

final class WalletLottieLayer: LoomHostedLayer {
    private static let lock = Bundle.module.url(forResource: "WalletCommentLock", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private static let staking = Bundle.module.url(forResource: "WalletStakingOk", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private var current: (CGSize, Int, LottiePlayPolicy, CGColor)?
    let layer = CALayer()
    private var player: AnimationPlayerContext?
    private var generation = 0

    init() {
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull(), "contentsScale": NSNull()]
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let lock = element.style.image == "walletCommentLock"
        guard size.width > 0, size.height > 0, let data = lock ? Self.lock : Self.staking else { return }
        let policy: LottiePlayPolicy
        if lock {
            guard case let .record(frames) = element.style.playback,
                  let first = frames["first"]?.asInt.flatMap(Int32.init(exactly:)),
                  let start = frames["start"]?.asInt.flatMap(Int32.init(exactly:)),
                  let end = frames["end"]?.asInt.flatMap(Int32.init(exactly:)),
                  0 <= start, start <= first, first <= end, end <= 29 else { return }
            policy = .loopAt(firstStart: first, range: start ... end)
        } else {
            policy = element.style.image == "walletStakingOk:still" ? .framesCount(1) : .onceEnd
        }
        let tint = theme.color(element.style.tint, default: "accent")
        let backing = max(1, Int(scale))
        if let current, current == (size, backing, policy, tint) { return }
        current = (size, backing, policy, tint)
        let key = LottieAnimationEntryKey(key: .bundle(lock ? "WalletCommentLock" : "WalletStakingOk"), size: size, backingScale: backing)
        play(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: policy, colors: [LottieColor(keyPath: "", cgColor: tint)]))
    }

    func play(_ animation: LottieAnimation) {
        generation &+= 1
        let playing = generation
        layer.contentsScale = CGFloat(animation.backingScale)
        player = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            guard let image = frame.image else { return }
            lottieDispatchMain { [weak self] in
                guard let self, generation == playing else { return }
                layer.contents = image
            }
        }, release: {}, updateState: { [weak self] state in
            guard state == .finished || state == .failed || state == .stoped else { return }
            lottieDispatchMain { [weak self] in
                guard let self, generation == playing else { return }
                player = nil
            }
        })
    }
}
