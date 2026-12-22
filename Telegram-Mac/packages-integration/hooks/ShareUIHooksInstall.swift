import ChatCore; import InputDataUI
import AppAnalytics
import ChatListUI
import ChatUI
import EntertainmentUI
import InputView
import LoomUI
import LoomAppKit
import Postbox
import TelegramContext
import TelegramTheme
import SwiftSignalKit
import FeatureScreensUI

extension SelectCallbackObject: @retroactive ShareSelectCallbackObject {

}

final class ChatContextQuerySubscription {
    private(set) var current: ChatPresentationInputQuery?
    private var subscription: MetaDisposable?

    deinit { cancel() }

    func cancel() {
        subscription?.dispose()
        subscription = nil
        current = nil
    }

    func subscribe(_ query: ChatContextQueryResult?, apply: @escaping (ChatContextQueryUpdate) -> Void) {
        guard let (input, updates) = query else { return }
        cancel()
        current = input
        let pending = MetaDisposable()
        subscription = pending
        pending.set((updates |> deliverOnMainQueue).start(next: apply))
    }
}

extension ChatTextInputState {
    func replacingMention(with peer: Peer) -> ChatTextInputState? {
        guard let (range, types, _) = textInputStateContextQueryRangeAndType(self, includeContext: false), types.contains(.mention) else { return nil }
        let address = peer.addressName
        let name = address ?? peer.compactDisplayTitle
        let start = inputText.utf16.distance(from: inputText.startIndex, to: range.lowerBound) - (address == nil ? 1 : 0)
        guard start >= 0, start <= selectionRange.upperBound else { return nil }
        let marks: [ChatTextInputAttribute] = address == nil ? [.uid(0 ..< name.utf16.count, peer.id.id._internalGetInt64Value())] : []
        let mention = Updated_ChatTextInputState(string: name + " ", attributes: marks)
        return textInputState().inserting(mention, replacing: start ..< selectionRange.upperBound).textInputState()
    }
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

func installShareUIHooks() {
    var hooks = ShareUIHooks()
    hooks.makeCommentAssistant = { context, presentation, origin, onEmoji, onMention in
        AppShareCommentAssistant(context: context, presentation: presentation, origin: origin, onEmoji: onEmoji, onMention: onMention)
    }
    hooks.openForumTopic = { threadId, peerId, context, initialAction, isMonoforum, analyticsContext in
        ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: isMonoforum, analyticsContext: analyticsContext)
    }
    hooks.clearChatSelection = { navigation in
        ChatController.binding(navigation.controller)?.chatInteraction.update({ $0.withoutSelectionState() })
    }
    hooks.tryApplyReplyInCurrentChat = { navigation, peerId, subject in
        guard let controller = ChatController.binding(navigation.controller), controller.chatInteraction.chatLocation == .peer(peerId) else {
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
        guard let controller = ChatController.binding(navigation.controller) else { return false }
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
        navigation.stack.first { ChatController.binding($0)?.chatInteraction.peerId == peerId } != nil
    }
    hooks.inheritChatAnalyticsContext = { controller, origin in
        ChatController.binding(controller)?.inheritAnalyticsContext(origin)
    }
    hooks.canForwardMessageToPeer = { message, peer in
        message.possibilityForwardTo(peer)
    }
    ShareUIHooks.install(hooks)
}
