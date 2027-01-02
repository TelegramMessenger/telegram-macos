import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class WalletLottieLayer: LoomHostedArtwork {
    private static let lock = Bundle.module.url(forResource: "WalletCommentLock", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private static let gram = Bundle.module.url(forResource: "GramDiamondLight", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private static let staking = Bundle.module.url(forResource: "WalletStakingOk", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private typealias Playback = (size: CGSize, scale: Int, policy: LottiePlayPolicy, tint: LoomColor?)
    private var current: Playback?
    private let collectible: String?
    private var request: Disposable?
    private var data: Data?
    private var wanted: Playback?
    private var player: AnimationPlayerContext?
    private var generation = 0

    init() {
        collectible = nil
        super.init(playsMedia: false)
        layer.contentsGravity = .resize
    }

    @available(macOS 10.15, *)
    init(context: any AccountContextProtocol, file: TelegramMediaWebFile, address: String, synchronous: Bool) {
        collectible = "wallet_collectible_\(address)_\(file.resource.id.stringRepresentation)"
        super.init()
        layer.contentsGravity = .resize
        request = walletCollectibleLottieContents(context: context, file: file, synchronous: synchronous) { [weak self] data in
            self?.data = data
            self?.playCollectible()
        }
    }

    deinit { request?.dispose() }

    override func arrange(_ slot: LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        if playsMedia {
            let policy: LottiePlayPolicy = slot.image.contains(":still:") ? .framesCount(1) : .onceEnd
            wanted = size.width > 0 && size.height > 0 ? (size, scale.animationScale, policy, nil) : nil
            playCollectible()
            return
        }
        let lock = slot.image == "walletCommentLock", gram = slot.image == "walletGramDiamond"
        guard size.width > 0, size.height > 0, let data = gram ? Self.gram : lock ? Self.lock : Self.staking else { return }
        let policy: LottiePlayPolicy
        if lock {
            guard case let .record(frames) = slot.playback,
                  let first = frames["first"]?.asInt.flatMap(Int32.init(exactly:)),
                  let start = frames["start"]?.asInt.flatMap(Int32.init(exactly:)),
                  let end = frames["end"]?.asInt.flatMap(Int32.init(exactly:)),
                  0 <= start, start <= first, first <= end, end <= 29 else { return }
            policy = .loopAt(firstStart: first, range: start ... end)
        } else if gram, case let .record(state) = slot.embedState, state["loops"] == true {
            policy = .loop
        } else {
            policy = slot.image == "walletStakingOk:still" ? .framesCount(1) : .onceEnd
        }
        let tint = theme.color(slot.tint, default: "accent")
        play(data, name: gram ? "GramDiamondLight" : lock ? "WalletCommentLock" : "WalletStakingOk", playback: (size, scale.animationScale, policy, tint))
    }

    override func playbackChanged() {
        guard playsMedia else { return }
        if isPlayable {
            playCollectible()
        } else {
            generation &+= 1
            if player != nil { current = nil }
            player = nil
        }
    }

    func replay() {
        current = nil
        playCollectible()
    }

    private func playCollectible() {
        guard isPlayable, let data, let collectible, let wanted else { return }
        play(data, name: collectible, playback: wanted)
    }

    private func play(_ data: Data, name: String, playback: Playback) {
        if let current, current == playback { return }
        current = playback
        let key = LottieAnimationEntryKey(key: .bundle(name), size: playback.size, backingScale: playback.scale)
        let colors = name == "GramDiamondLight" ? [] : playback.tint.map { [LottieColor(keyPath: "", cgColor: $0)] } ?? []
        let animation = LottieAnimation(compressed: data, key: key, cachePurpose: .none, playPolicy: playback.policy, colors: colors)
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
