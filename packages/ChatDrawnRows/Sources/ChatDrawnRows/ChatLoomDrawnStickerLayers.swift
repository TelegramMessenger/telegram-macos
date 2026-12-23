import InlineStickerLayer
import LocalAnimations
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import PlatformServices; import FoundationUtils

public final class ChatLoomDrawnFileStickerLayer: LoomHostedArtwork {
    public typealias Source = (file: TelegramMediaFile, context: any AccountContextProtocol)

    private let resolve: () -> Source?
    private var sticker: InlineStickerItemLayer?
    private var shown: (id: MediaId, size: CGSize)?
    private weak var context: (any AccountContextProtocol)?

    public init(resolve: @escaping () -> Source?) {
        self.resolve = resolve
        super.init()
    }

    public static func fittedFrame(_ file: TelegramMediaFile, in size: CGSize) -> CGRect {
        let fitted = file.dimensions?.size.aspectFitted(size) ?? size
        return CGRect(x: ((size.width - fitted.width) / 2).rounded(), y: ((size.height - fitted.height) / 2).rounded(),
                      width: fitted.width, height: fitted.height)
    }

    public override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard let source = resolve() else { return }
        let frame = Self.fittedFrame(source.file, in: size)
        if let sticker, shown?.id == source.file.fileId, shown?.size == size {
            sticker.frame = frame
            return
        }
        sticker?.removeFromSuperlayer()
        let policy: LottiePlayPolicy = LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) ? .onceEnd : .loop
        let current = InlineStickerItemLayer(account: source.context.account, file: source.file, size: frame.size, playPolicy: policy)
        current.superview = host
        current.isPlayable = false
        current.frame = frame
        layer.addSublayer(current)
        sticker = current
        shown = (source.file.fileId, size)
        context = source.context
        playbackChanged()
    }

    public override func hostChanged() { sticker?.superview = host }

    public override func playbackChanged() {
        sticker?.isPlayable = isPlayable && context?.isLite(.stickers) == false
    }
}

final class ChatLoomDrawnLocalStickerLayer: LoomHostedArtwork {
    let player: LottieLayerPlayer
    private let sticker: LocalAnimatedSticker
    private let data: () -> Data?
    private let policy: LottiePlayPolicy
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

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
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

public enum ChatLoomDrawnGiveaway {
    static func hostedLayer(argument: String) -> LoomHostedLayer? {
        guard let sticker = LocalAnimatedSticker(rawValue: argument) else { return nil }
        return ChatLoomDrawnLocalStickerLayer(sticker: sticker, policy: ChatDrawnRowsHooks.shared.localStickerPolicy(sticker))
    }
}
