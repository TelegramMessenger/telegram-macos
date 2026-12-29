import ChatMessageContent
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
import PreviewSenderUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ChatAgentGlow: @retroactive PreviewSenderAgentGlowHost {}

extension ChatLoomAttachmentPreview: @retroactive PreviewSenderMediaContentViewHost {
    public func update(with media: EngineMedia, size: CGSize, parameters: ChatMediaLayoutParameters?) {
        update(media: media._asMedia(), size: size, parameters: parameters)
    }
}

func previewSenderChatHooks() -> PreviewSenderChatHooks {
    var hooks = PreviewSenderChatHooks()
    hooks.makeMediaContentView = { ChatLoomAttachmentPreview.forSender(context: $1, kind: ChatLoomMediaView.kind(for: $0._asMedia())) }
    hooks.mediaContentIdentifier = { ChatLoomMediaView.kind(for: $0._asMedia()).rawValue }
    hooks.makeMessageEffectsPanel = { context, peerId, reactions, current, resolvedTheme, aboveText, openPremium, updateEffect in
        let selected = current.map { [EmojiesSectionRowItem.SelectedItem(source: .custom($0.effect.effectSticker.fileId.id), style: .transparent)] } ?? []
        let reveal: (StickerFrameSource) -> Void = { view in
            ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: { sticker, fromRect in
                updateEffect(sticker.file.fileId.id, fromRect)
            }, moveTop: true, mode: .messageEffects).show(view)
        }

        return ContextAddReactionsListView.messageEffectsPanel(context: context, effects: reactions, selected: current?.effect.effectSticker.fileId.id,
            title: aboveText, presentation: resolvedTheme, openPremium: openPremium, reveal: reveal, update: updateEffect)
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
