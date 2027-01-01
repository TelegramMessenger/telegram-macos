import Foundation
import ChatModeTypes
import PlatformServices; import FoundationUtils
import TelegramCore
import TelegramContext
import InlineStickerLayer
import InputDataUI
import TelegramUtils
import FeatureNavigation
import LoomApp
import LoomUI

final class ChatListHeaderTitle {
    weak var screen: LoomEmbeddedScreen?
    private var peer: EnginePeer?
    private var liteEmoji = false
    private var badgeGeneration = 0
    private weak var effectPanel: PlatformAuxiliaryWindow?

    deinit {
        closeEffectPanel()
    }

    func facts(_ text: String) -> Value {
        .record(["text": .string(text), "status": .bool(peer != nil), "liteEmoji": .bool(liteEmoji),
                 "nameMarks": peer.map { .record(LoomPeerRecord.marks($0._asPeer())) } ?? .null])
    }

    func updateStatus(_ peer: EnginePeer?, context: any AccountContextProtocol) {
        let previous = self.peer
        self.peer = peer
        guard let peer else {
            badgeGeneration += 1
            _ = screen?.handle("statusFlight", [.bool(false)])
            closeEffectPanel()
            return
        }
        liteEmoji = context.isLite(.emoji)
        if previous?.id != peer.id || previous?.emojiStatus?.fileId != peer.emojiStatus?.fileId {
            badgeGeneration += 1
            _ = screen?.handle("statusFlight", [.bool(false)])
        }
        if previous != nil, let interactive = (context as? ReactionsContextProviding)?.reactions.interactiveStatus, let fileId = interactive.fileId,
           fileId == peer.emojiStatus?.fileId, !context.isLite(.emoji_effects),
           let view = screen?.platformView, let frame = view.pageRect(id: "header-status") {
            playAnimation(fileId, from: interactive.rect, to: view.convert(frame, to: nil), context: context)
        }
    }

    private func closeEffectPanel() {
        effectPanel?.owner = nil
        effectPanel?.hide()
        effectPanel = nil
    }

    private func playAnimation(_ fileId: Int64, from source: NSRect?, to target: NSRect, context: any AccountContextProtocol) {
        badgeGeneration += 1
        let generation = badgeGeneration
        _ = screen?.handle("statusFlight", [.bool(true)])
        let play: () -> Void = { [weak self] in
            guard let self, self.badgeGeneration == generation else { return }
            _ = self.screen?.handle("statusFlight", [.bool(false)])
            guard let view = self.screen?.platformView, let window = view.hostWindow, let frame = view.pageRect(id: "header-status") else { return }
            self.effectPanel = FeatureSceneEffectsHooks.playReaction(fileId, size: CGSize(width: 160, height: 120), over: view.convert(frame, to: nil), in: window, context: context)
        }
        if let source {
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: target.size)
            let from = source.origin.offsetBy(dx: source.width / 2, dy: source.height / 2)
            let to = target.origin.offsetBy(dx: target.width / 2, dy: target.height / 2)

            let completed: (Bool) -> Void = { [weak self] _ in
                DispatchQueue.main.async {
                    guard self != nil else { return }
                    play()
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                }
            }
            _ = context.window.fly(layer, from: from, to: to, completion: completed)
        } else {
            play()
        }
    }
}
