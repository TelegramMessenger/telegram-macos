import Cocoa
import InlineStickerLayer
import LocalAgent
import LoomCore
import LoomUI
import TGUIKit
import TelegramCore

final class AIAgentAvatarStickerLayer: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private let avatar: LocalAgentAvatar
    private let fadesOut: Bool
    private let playback: AIAgentAvatarPlayback?
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var played = false
    private var size: CGSize = .zero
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

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
        playIfNeeded()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, self.size != size else { return }
        self.size = size
        layer.cornerRadius = min(size.width, size.height) / 2
        playIfNeeded()
    }

    private func playIfNeeded() {
        guard size.width > 0, size.height > 0, !played, sticker == nil else { return }
        if let playback {
            guard view?.window != nil, !playback.played else { return }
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
        let backdrop = AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: avatar.shape, size: side * System.backingScale, drawsEmoji: false)
        current.contentDidUpdate = { [weak self, weak current] _ in
            let show = {
                guard let self, let current, current.opacity == 0, self.sticker === current else { return }
                self.layer.contents = backdrop
                current.opacity = 1
            }
            if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
        }
        let fadesOut = self.fadesOut
        let finished = self.finished
        current.triggerOnState = (.finished, { [weak self, weak current] _ in
            DispatchQueue.main.async {
                guard let self, let current, self.sticker === current else { return }
                self.sticker = nil
                self.layer.contents = nil
                guard fadesOut else {
                    current.removeFromSuperlayer()
                    finished()
                    return
                }
                current.animateAlpha(from: CGFloat(current.opacity), to: 0, duration: 0.25, removeOnCompletion: false, completion: { [weak current] _ in
                    current?.removeFromSuperlayer()
                    finished()
                })
            }
        })
        sticker = current
        current.isPlayable = true
    }
}
