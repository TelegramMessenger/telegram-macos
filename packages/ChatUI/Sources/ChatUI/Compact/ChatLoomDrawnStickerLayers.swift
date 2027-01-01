import LocalAnimations
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import PlatformServices; import FoundationUtils

final class ChatLoomDrawnLocalStickerLayer: LoomSlotArtwork {
    let player: LottieLayerPlayer
    private let sticker: LocalAnimatedSticker
    private let data: () -> Data?
    let policy: LottiePlayPolicy
    private let colors: [LottieColor]
    private let onFinish: (() -> Void)?
    private var size: CGSize = .zero
    private var playing = false
    private var finished = false
    private let states = MetaDisposable()

    convenience init(sticker: LocalAnimatedSticker, policy: LottiePlayPolicy) {
        self.init(sticker: sticker, policy: policy, data: { sticker.data })
    }

    init(sticker: LocalAnimatedSticker, policy: LottiePlayPolicy, data: @escaping () -> Data?, colors: [LottieColor] = [], onFinish: (() -> Void)? = nil) {
        (self.sticker, self.data, self.policy, self.colors, self.onFinish, player) = (sticker, data, policy, colors, onFinish, LottieLayerPlayer(frame: .zero))
        super.init(player.layer)
        states.set(player.state.start(next: { [weak self] state in
            guard let self, state == .finished, self.player.animation?.playPolicy == self.policy else { return }
            self.finished = true
            self.onFinish?()
        }))
    }

    deinit {
        states.dispose()
    }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        resize(size)
    }

    func resize(_ size: CGSize) {
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        load(policy: playing ? policy : .framesCount(1))
    }

    override func playbackChanged() {
        guard playing != isPlayable else { return }
        playing = isPlayable
        guard size != .zero else { return }
        if playing, !finished {
            load(policy: policy)
        } else if !playing, !finished, player.animation?.playPolicy == policy {
            load(policy: .media(loop: false, still: false, held: Int(player.currentFrame ?? 0), from: nil, to: nil))
        }
    }

    private func load(policy: LottiePlayPolicy) {
        guard let data = data() else { return }
        player.layer.bounds = CGRect(origin: .zero, size: size)
        player.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle(sticker.rawValue), size: size),
                                   cachePurpose: .temporaryLZ4(.thumb), playPolicy: policy, maximumFps: 60, colors: colors), reset: true)
    }
}
