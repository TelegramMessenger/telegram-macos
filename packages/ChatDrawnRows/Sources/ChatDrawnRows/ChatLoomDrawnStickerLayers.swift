import Cocoa
import InlineStickerLayer
import LocalAnimations
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import LoomAppKit; import FoundationUtils

public final class ChatLoomDrawnFileStickerLayer: LoomHostedLayer {
    public typealias Source = (file: TelegramMediaFile, context: any AccountContextProtocol)

    public let layer: CALayer = SimpleLayer()
    private let resolve: () -> Source?
    private var sticker: InlineStickerItemLayer?
    private var shown: (id: MediaId, size: CGSize)?
    private weak var context: (any AccountContextProtocol)?
    private weak var view: NSView?
    private var playable = false

    public init(resolve: @escaping () -> Source?) {
        self.resolve = resolve
    }

    public var playsMedia: Bool { true }

    public static func fittedFrame(_ file: TelegramMediaFile, in size: CGSize) -> CGRect {
        let fitted = file.dimensions?.size.aspectFitted(size) ?? size
        return CGRect(x: ((size.width - fitted.width) / 2).rounded(), y: ((size.height - fitted.height) / 2).rounded(),
                      width: fitted.width, height: fitted.height)
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard let source = resolve() else { return }
        let frame = Self.fittedFrame(source.file, in: size)
        if let sticker, shown?.id == source.file.fileId, shown?.size == size {
            sticker.frame = frame
            return
        }
        sticker?.removeFromSuperlayer()
        let policy: LottiePlayPolicy = LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) ? .onceEnd : .loop
        let current = InlineStickerItemLayer(account: source.context.account, file: source.file, size: frame.size, playPolicy: policy)
        current.superview = view
        current.isPlayable = false
        current.frame = frame
        layer.addSublayer(current)
        sticker = current
        shown = (source.file.fileId, size)
        context = source.context
        setPlayable(playable)
    }

    public func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    public func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable && context?.isLite(.stickers) == false
    }
}

final class ChatLoomDrawnLocalStickerLayer: LoomHostedLayer {
    let player = LottieLayerPlayer(frame: .zero)
    private let sticker: LocalAnimatedSticker
    private let data: () -> Data?
    private let policy: LottiePlayPolicy
    private var size: CGSize = .zero
    private var playable = false
    private var finished = false
    private let states = MetaDisposable()

    convenience init(sticker: LocalAnimatedSticker, policy: LottiePlayPolicy) {
        self.init(sticker: sticker, policy: policy, data: { sticker.data })
    }

    init(sticker: LocalAnimatedSticker, policy: LottiePlayPolicy, data: @escaping () -> Data?) {
        self.sticker = sticker
        self.data = data
        self.policy = policy
        states.set(player.state.start(next: { [weak self] state in
            guard let self, state == .finished, self.player.animation?.playPolicy == self.policy else { return }
            self.finished = true
        }))
    }

    deinit {
        states.dispose()
    }

    var layer: CALayer { player.layer }

    var playsMedia: Bool { true }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        resize(size)
    }

    func resize(_ size: CGSize) {
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        load(policy: playable ? policy : .framesCount(1))
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        guard size != .zero else { return }
        if playable, !finished {
            load(policy: policy)
        } else if !playable, !finished, player.animation?.playPolicy == policy {
            load(policy: .media(loop: false, still: false, held: Int(player.currentFrame ?? 0), from: nil, to: nil))
        }
    }

    private func load(policy: LottiePlayPolicy) {
        guard let data = data() else { return }
        player.layer.bounds = CGRect(origin: .zero, size: size)
        player.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle(sticker.rawValue), size: size),
                                   cachePurpose: .temporaryLZ4(.thumb), playPolicy: policy, maximumFps: 60), reset: true)
    }
}

public enum ChatLoomDrawnGiveaway {
    static func hostedLayer(argument: String) -> LoomHostedLayer? {
        guard let sticker = LocalAnimatedSticker(rawValue: argument) else { return nil }
        return ChatLoomDrawnLocalStickerLayer(sticker: sticker, policy: ChatDrawnRowsHooks.shared.localStickerPolicy(sticker))
    }
}
