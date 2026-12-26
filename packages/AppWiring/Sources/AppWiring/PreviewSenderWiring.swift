import ChatCompactRows
import ChatCore
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import LottiePlayer
import PlatformServices
import Postbox
import PreviewSenderUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ChatAgentGlow: @retroactive PreviewSenderAgentGlowHost {}

extension ChatLoomAttachmentPreview: @retroactive PreviewSenderMediaContentViewHost {
    public func update(with media: Media, size: CGSize, parameters: ChatMediaLayoutParameters?) {
        update(media: media, size: size, parameters: parameters)
    }
}

func previewSenderChatHooks() -> PreviewSenderChatHooks {
    var hooks = PreviewSenderChatHooks()
    hooks.makeMediaContentView = { ChatLoomAttachmentPreview.forSender(context: $1, kind: ChatLoomMediaView.kind(for: $0)) }
    hooks.mediaContentIdentifier = { ChatLoomMediaView.kind(for: $0).rawValue }
    hooks.makeMessageEffectsPanel = { context, peerId, reactions, current, resolvedTheme, aboveText, openPremium, updateEffect in
        let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
        let w_width = width + 20
        let aboveText = ContextAddReactionsListView.premiumHint(aboveText, width: w_width, presentation: resolvedTheme, openPremium: openPremium)

        let rect = CGRect(x: 0, y: 0, width: w_width, height: 40 + 20 + aboveText.frame.height + 4)
        let panel = Hosts.current.popupPanel(rect, holding: nil)

        let selected = current.map { [EmojiesSectionRowItem.SelectedItem(source: .custom($0.effect.effectSticker.fileId.id), style: .transparent)] } ?? []
        let reveal: (StickerFrameSource) -> Void = { view in
            ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: { sticker, fromRect in
                updateEffect(sticker.file.fileId.id, fromRect)
            }, moveTop: true, mode: .messageEffects).show(view)
        }

        let available: [ContextReaction] = Array(reactions.map { value in
            .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
        }.prefix(7))

        let reactionsView = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
            if case let .custom(fileId) = value {
                updateEffect(fileId, fromRect)
            }
        }, revealReactions: reveal, aboveText: aboveText)
        panel.contentHost?.attachSlot(reactionsView, below: nil)
        reactionsView.autoresizingMask = [.width, .height]
        return panel
    }
    hooks.makeAgentGlow = { host, rect, cornerRadius in
        InputDataUIHooks.loomEnvironment(theme).flatMap { ChatAgentGlow(host: host, rect: rect, cornerRadius: cornerRadius, environment: $0) }
    }
    return hooks
}

func installPreviewSenderAppActions() {
    AppActions.register(.previewSenderMakeEmojies) { context, presentation in
        let panel = EmojiesPanel()
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, native: ["panel": panel, "presentation": presentation as Any]) as? LoomScreenController else { return nil }
        return PreviewSenderEmojies(controller: emojis, update: { peerId, sendEmoji, sendAnimatedEmoji, chatInteraction in
            let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
            interactions.sendEmoji = sendEmoji
            interactions.sendAnimatedEmoji = sendAnimatedEmoji
            panel.update(with: interactions, chatInteraction: chatInteraction)
        })
    }
}
