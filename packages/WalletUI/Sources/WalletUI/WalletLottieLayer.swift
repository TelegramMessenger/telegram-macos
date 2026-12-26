import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices

final class WalletLottieLayer: LoomLayerProvider {
    private static let lock = Bundle.module.url(forResource: "WalletCommentLock", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private static let gram = Bundle.module.url(forResource: "GramDiamondLight", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private static let staking = Bundle.module.url(forResource: "WalletStakingOk", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private var current: (CGSize, Int, LottiePlayPolicy, LoomColor)?
    let nativeContent: LoomHostLayer = SimpleLayer()
    private var player: AnimationPlayerContext?
    private var generation = 0

    init() {
        layer.contentsGravity = .resize
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let lock = element.style.image == "walletCommentLock", gram = element.style.image == "walletGramDiamond"
        guard size.width > 0, size.height > 0, let data = gram ? Self.gram : lock ? Self.lock : Self.staking else { return }
        let policy: LottiePlayPolicy
        if lock {
            guard case let .record(frames) = element.style.playback,
                  let first = frames["first"]?.asInt.flatMap(Int32.init(exactly:)),
                  let start = frames["start"]?.asInt.flatMap(Int32.init(exactly:)),
                  let end = frames["end"]?.asInt.flatMap(Int32.init(exactly:)),
                  0 <= start, start <= first, first <= end, end <= 29 else { return }
            policy = .loopAt(firstStart: first, range: start ... end)
        } else if gram, case let .record(state) = element.style.embedState, state["loops"] == true {
            policy = .loop
        } else {
            policy = element.style.image == "walletStakingOk:still" ? .framesCount(1) : .onceEnd
        }
        let tint = theme.color(element.style.tint, default: "accent")
        let backing = scale.animationScale
        if let current, current == (size, backing, policy, tint) { return }
        current = (size, backing, policy, tint)
        let key = LottieAnimationEntryKey(key: .bundle(gram ? "GramDiamondLight" : lock ? "WalletCommentLock" : "WalletStakingOk"), size: size, backingScale: backing)
        play(LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: policy, colors: gram ? [] : [LottieColor(keyPath: "", cgColor: tint)]))
    }

    func stop() -> Bool {
        generation &+= 1
        defer { player = nil }
        return player != nil
    }

    func play(_ animation: LottieAnimation) {
        generation &+= 1
        let playing = generation
        withoutLayerActions { layer.contentsScale = CGFloat(animation.backingScale) }
        player = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            guard let image = frame.image else { return }
            lottieDispatchMain { [weak self] in
                guard let self, generation == playing else { return }
                withoutLayerActions { self.layer.contents = image }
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
