import AppAnalytics
import ChatCore
import ChatInputPanel
import ChatInputText
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import FeatureScreensUI
import InputDataUI
import InputView
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramTheme

public func shareHooks() -> ShareUIHooks {
    var hooks = ShareUIHooks()
    hooks.makeCommentAssistant = { context, presentation, origin, onEmoji, onMention in
        AppShareCommentAssistant(context: context, presentation: presentation, origin: origin, onEmoji: onEmoji, onMention: onMention)
    }
    hooks.openForumTopic = { threadId, peerId, context, initialAction, isMonoforum, analyticsContext in
        ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: isMonoforum, analyticsContext: analyticsContext)
    }
    hooks.clearChatSelection = { navigation in
        openedChat(navigation.controller)?.chatInteraction.update({ $0.withoutSelectionState() })
    }
    hooks.tryApplyReplyInCurrentChat = { navigation, peerId, subject in
        guard let controller = openedChat(navigation.controller), controller.chatInteraction.chatLocation == .peer(peerId) else {
            return false
        }
        controller.chatInteraction.update({ current in
            current.withoutSelectionState().updatedInterfaceState {
                $0.withUpdatedReplyMessageId(subject)
            }
        })
        return true
    }
    hooks.tryApplyForwardInCurrentChat = { navigation, peerId, messageIds, comment, origin in
        guard let controller = openedChat(navigation.controller) else { return false }
        let interaction = controller.chatInteraction
        if let peerId, interaction.chatLocation != .peer(peerId) || interaction.mode != .history { return false }
        controller.inheritAnalyticsContext(origin)
        interaction.update { current in
            current.withoutSelectionState().updatedInterfaceState { state in
                let updated = state.withUpdatedForwardMessageIds(messageIds)
                return peerId == nil ? updated : updated.withUpdatedInputState(comment ?? current.effectiveInput)
            }
        }
        return true
    }
    hooks.hasChatController = { navigation, peerId in
        navigation.stack.first { openedChat($0)?.chatInteraction.peerId == peerId } != nil
    }
    hooks.inheritChatAnalyticsContext = { controller, origin in
        openedChat(controller)?.inheritAnalyticsContext(origin)
    }
    hooks.canForwardMessageToPeer = { message, peer in
        message.possibilityForwardTo(peer)
    }
    return hooks
}

private func openedChat(_ screen: LoomScreenHost?) -> (any ChatInterfaceController)? {
    (screen as? LoomScreenController)?.pageSession as? any ChatInterfaceController
}

private final class AppShareCommentAssistant: ShareCommentAssistant {
    let emojiController: LoomScreenHost?
    private let context: any AccountContextProtocol
    private let emojiPanel = EmojiesPanel()
    private let contextChatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private let contextQuery = ChatContextQuerySubscription()
    private var currentCommentState = ChatTextInputState()

    init(
        context: any AccountContextProtocol,
        presentation: TelegramPresentationTheme?,
        origin: AnalyticsContext,
        onEmoji: @escaping (String, String?) -> Void,
        onMention: @escaping (String, [ChatTextInputAttribute]) -> Void
    ) {
        self.context = context
        self.emojiController = LoomScreens.controller("entertainment.emojies", context: context, native: ["panel": emojiPanel, "presentation": presentation as Any]) as? LoomScreenController
        self.emojiController?.analyticsContext = origin
        self.contextChatInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        self.contextChatInteraction.inheritedAnalyticsContext = origin
        self.inputContextHelper = InputContextHelper(chatInteraction: contextChatInteraction)

        let interactions = EntertainmentInteractions(.emoji, peerId: PeerId(0))
        interactions.sendEmoji = { emojiText, _ in
            onEmoji(emojiText, nil)
        }
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            let text = (file.customEmojiText ?? file.stickerText ?? "😀").fixed
            onEmoji(text, String(file.fileId.id))
        }
        emojiPanel.update(with: interactions, chatInteraction: contextChatInteraction)

        contextChatInteraction.movePeerToInput = { [weak self] peer in
            guard let self, let updated = self.currentCommentState.replacingMention(with: peer) else { return }
            self.currentCommentState = updated
            self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updated) }
            onMention(updated.inputText, updated.attributes)
        }
    }

    func updateMentions(state: ChatTextInputState, groupPeers: [Peer], in view: LoomView, anchor: LoomPresentationHost) {
        currentCommentState = state
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(state) }

        let applyResult: (ChatPresentationInputQueryResult?) -> Void = { [weak self, weak view, weak anchor] result in
            guard let self, let view, let anchor else { return }
            self.inputContextHelper.context(with: result, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: true)
        }

        guard let (range, types, _) = textInputStateContextQueryRangeAndType(state, includeContext: false), types.contains(.mention),
              let query = chatContextQueryForSearchMention(chatLocations: groupPeers.map { .peer($0.id) }, .mention(query: String(state.inputText[range]), includeRecent: false), currentQuery: contextQuery.current, context: context) else {
            contextQuery.cancel()
            applyResult(nil)
            return
        }
        var previous: ChatPresentationInputQueryResult?
        contextQuery.subscribe(query) { transform in
            previous = transform(previous)
            applyResult(previous)
        }
    }

    func clearMentions(in view: LoomView, anchor: LoomPresentationHost, animated: Bool) {
        inputContextHelper.context(with: nil, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: animated)
    }

    func close() {
        emojiController?.closePopover()
        contextQuery.cancel()
    }
}
