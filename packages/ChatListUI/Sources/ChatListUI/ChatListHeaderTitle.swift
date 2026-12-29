import Foundation
import ChatModeTypes
import PlatformServices; import FoundationUtils
import TelegramCore
import TelegramContext
import InlineStickerLayer
import TelegramUtils
import FeatureNavigation
import LoomCore
import LoomUI

final class ChatListHeaderTitle {
    var statusPlacement: (() -> (window: PlatformWindow, frame: NSRect)?)?
    private(set) var badge: PremiumStatusLayer?
    private var hasStatus = false
    private var badgeGeneration = 0
    private weak var effectPanel: PlatformAuxiliaryWindow?

    deinit {
        closeEffectPanel()
    }

    func facts(_ text: String) -> Value {
        .record(["text": .string(text), "status": .bool(hasStatus), "statusKey": .string(statusKey),
                 "statusWidth": .double(Double(badge?.size.width ?? 0)), "statusHeight": .double(Double(badge?.size.height ?? 0))])
    }

    private var statusKey: String { "layer:chatlist.header.status:\(badgeGeneration)" }

    func hostedLayer(for element: any LoomMediaSlot) -> LoomHostedLayer? {
        element.image == statusKey ? badge : nil
    }

    func updateStatus(_ peer: EnginePeer?, context: any AccountContextProtocol, animated: Bool) {
        guard let peer else {
            hasStatus = false
            badge = nil
            closeEffectPanel()
            return
        }
        var interactiveStatus: (fileId: Int64?, rect: NSRect?)? = nil
        if hasStatus, statusPlacement?() != nil, let interactive = (context as? ReactionsContextProviding)?.reactions.interactiveStatus, !context.isLite(.emoji_effects) {
            interactiveStatus = (fileId: interactive.fileId, rect: interactive.rect)
        }
        hasStatus = true
        if badge != nil, interactiveStatus?.fileId != nil {
            badge = nil
            badgeGeneration += 1
        }
        if let current = PremiumStatusLayer.layer(peer._asPeer(), account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, isBig: true, playTwice: true, cached: badge, animated: animated) {
            if current !== badge {
                badge = current
                badgeGeneration += 1
            }
        } else {
            badge = nil
        }
        if let interactive = interactiveStatus {
            playAnimation(interactive, context: context)
        }
    }

    private func closeEffectPanel() {
        effectPanel?.owner = nil
        effectPanel?.hide()
        effectPanel = nil
    }

    private func playAnimation(_ status: (fileId: Int64?, rect: NSRect?), context: any AccountContextProtocol) {
        guard let badge, let fileId = status.fileId else { return }

        badge.playbackSuspended = true
        badge.layer.isHidden = true

        let play: () -> Void = { [weak self, weak badge] in
            guard let self, let badge else { return }
            badge.layer.isHidden = false
            badge.playbackSuspended = false
            guard let placement = self.statusPlacement?() else { return }

            self.effectPanel = FeatureSceneEffectsHooks.playReaction(fileId, size: CGSize(width: 160, height: 120), over: placement.frame, in: placement.window, context: context)
        }
        if let fromRect = status.rect, let toRect = statusPlacement?()?.frame {
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: badge.layer.frame.size)

            let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
            let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)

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
