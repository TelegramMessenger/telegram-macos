import Foundation
import InlineStickerLayer
import LocalAgent
import LoomCore
import LoomUI
import PlatformServices; import Colors
import TelegramCore

final class AIAgentAvatarStickerLayer: LoomSlotLayer {
    let nativeContent: LoomHostLayer = SimpleLayer()
    private let account: Account
    private let file: TelegramMediaFile
    private let avatar: LocalAgentAvatar
    private let fadesOut: Bool
    private let playback: AIAgentAvatarPlayback?
    private weak var view: PlatformHost? { didSet { sticker?.superview = view } }
    private var sticker: InlineStickerItemLayer?
    private var played = false
    private var size: CGSize = .zero
    private var scale: CGFloat = 2
    private let finished: () -> Void

    init(account: Account, file: TelegramMediaFile, avatar: LocalAgentAvatar, fadesOut: Bool, playback: AIAgentAvatarPlayback? = nil, finished: @escaping () -> Void) {
        self.account = account
        self.file = file
        self.avatar = avatar
        self.fadesOut = fadesOut
        self.playback = playback
        self.finished = finished
        layer.masksToBounds = true
    }

    deinit {
        if sticker != nil { finished() }
    }

    func attached(to view: LoomHost?) {
        self.view = view as? PlatformHost
        playIfNeeded()
    }

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, self.size != size else { return }
        self.size = size
        self.scale = scale
        layer.cornerRadius = min(size.width, size.height) / 2
        playIfNeeded()
    }

    private func playIfNeeded() {
        guard size.width > 0, size.height > 0, !played else { return }
        if let playback {
            guard view?.hostWindow != nil, !playback.played else { return }
            playback.played = true
        }
        played = true
        let side = min(size.width, size.height)
        let stickerSide = floorToScreenPixels(side * 0.7)
        let current = InlineStickerItemLayer(account: account, file: file, size: CGSize(width: stickerSide, height: stickerSide), playPolicy: .onceEnd, ignorePreview: true)
        current.superview = view
        current.frame = CGRect(x: floorToScreenPixels((size.width - stickerSide) / 2), y: floorToScreenPixels((size.height - stickerSide) / 2), width: stickerSide, height: stickerSide)
        current.opacity = 0
        layer.addSublayer(current)
        let backdrop = AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: avatar.shape, size: side * scale, drawsEmoji: false)
        current.contentDidUpdate = { [weak self] _ in
            let show = {
                guard let self, let current = self.sticker, current.opacity == 0 else { return }
                self.layer.contents = backdrop
                current.opacity = 1
            }
            if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
        }
        current.triggerOnState = (.finished, { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, let current = self.sticker else { return }
                self.sticker = nil
                self.layer.contents = nil
                if !self.fadesOut {
                    current.removeFromSuperlayer()
                }
                self.finished()
            }
        })
        sticker = current
        current.isPlayable = true
    }
}
