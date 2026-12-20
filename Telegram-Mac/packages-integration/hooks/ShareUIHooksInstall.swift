import Cocoa
import AppAnalytics
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import InputView
import LoomUI
import ShortPeerRow
import TGUIKit
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import SwiftSignalKit
import ShareUI

extension SelectCallbackObject: @retroactive ShareSelectCallbackObject {

}

private final class AppShareCommentAssistant: ShareCommentAssistant {
    let emojiController: ViewController?
    private let context: any AccountContextProtocol
    private let emojiPanel = EmojiesPanel()
    private let contextChatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    private var currentCommentState = ChatTextInputState()

    init(
        context: any AccountContextProtocol,
        presentation: TelegramPresentationTheme?,
        origin: AnalyticsContext,
        onEmoji: @escaping (String, String?) -> Void,
        onMention: @escaping (String, [ChatTextInputAttribute]) -> Void
    ) {
        self.context = context
        self.emojiController = EmojiesController(context, panel: emojiPanel, presentation: presentation)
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
            guard let self else { return }
            let textInputState = self.currentCommentState
            guard let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) else { return }
            let inputText = textInputState.inputText
            let name = peer.addressName ?? peer.compactDisplayTitle
            let distance = inputText.utf16.distance(from: range.lowerBound, to: range.upperBound)
            let replacementText = name + " "
            let atLength = peer.addressName != nil ? 0 : 1
            let start = max(0, textInputState.selectionRange.lowerBound - distance - atLength)
            let end = min(inputText.utf16.count, textInputState.selectionRange.upperBound)
            let nsText = NSMutableString(string: inputText)
            nsText.replaceCharacters(in: NSMakeRange(start, max(0, end - start)), with: replacementText)
            let updatedText = nsText as String
            let insertedRange = start ..< (start + replacementText.utf16.count)
            var attributes = textInputState.attributes.filter { $0.range.upperBound <= start }
            if peer.addressName == nil {
                attributes.append(.uid(insertedRange.lowerBound ..< max(insertedRange.lowerBound, insertedRange.upperBound - 1), peer.id.id._internalGetInt64Value()))
            }
            let updatedState = ChatTextInputState(inputText: updatedText, selectionRange: insertedRange.upperBound ..< insertedRange.upperBound, attributes: attributes)
            self.currentCommentState = updatedState
            self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updatedState) }
            onMention(updatedText, attributes)
        }
    }

    deinit {
        contextQueryState?.1.dispose()
    }

    func updateMentions(state: ChatTextInputState, groupPeers: [Peer], in view: LoomView, anchor: Control) {
        currentCommentState = state
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(state) }

        let applyResult: (ChatPresentationInputQueryResult?) -> Void = { [weak self, weak view, weak anchor] result in
            guard let self, let view, let anchor else { return }
            self.inputContextHelper.context(with: result, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: true)
        }

        guard let (possibleQueryRange, possibleTypes, _) = textInputStateContextQueryRangeAndType(state, includeContext: false),
              possibleTypes.contains(.mention) else {
            contextQueryState?.1.dispose()
            contextQueryState = nil
            applyResult(nil)
            return
        }

        let query = String(state.inputText[possibleQueryRange])
        if let (updatedState, updatedSignal) = chatContextQueryForSearchMention(chatLocations: groupPeers.map { .peer($0.id) }, .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context) {
            contextQueryState?.1.dispose()
            var previousResult: ChatPresentationInputQueryResult?
            contextQueryState = (updatedState, (updatedSignal |> deliverOnMainQueue).start(next: { transform in
                previousResult = transform(previousResult)
                applyResult(previousResult)
            }))
        } else {
            contextQueryState?.1.dispose()
            contextQueryState = nil
            applyResult(nil)
        }
    }

    func clearMentions(in view: LoomView, anchor: Control, animated: Bool) {
        inputContextHelper.context(with: nil, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: animated)
    }

    func close() {
        emojiController?.popover?.hide()
        contextQueryState?.1.dispose()
        contextQueryState = nil
    }
}

func installShareUIHooks() {
    var hooks = ShareUIHooks(chatListFilterId: { filter in
        return filter.id
    })
    hooks.makeFolderImages = { ChatListRowLoomMenu.emojiImages(context: $0) }
    hooks.makeCommentAssistant = { context, presentation, origin, onEmoji, onMention in
        AppShareCommentAssistant(context: context, presentation: presentation, origin: origin, onEmoji: onEmoji, onMention: onMention)
    }
    hooks.makeForumIconFile = { title, iconColor, isGeneral in
        ForumUI.makeIconFile(title: title, iconColor: iconColor, isGeneral: isGeneral)
    }
    hooks.openForumTopic = { threadId, peerId, context, initialAction, isMonoforum, analyticsContext in
        ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: isMonoforum, analyticsContext: analyticsContext)
    }
    hooks.clearChatSelection = { navigation in
        (navigation.controller as? ChatInterfaceController)?.chatInteraction.update({ $0.withoutSelectionState() })
    }
    hooks.tryApplyReplyInCurrentChat = { navigation, peerId, subject in
        guard let controller = navigation.controller as? ChatInterfaceController, controller.chatInteraction.chatLocation == .peer(peerId) else {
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
        if let peerId {
            guard let controller = navigation.controller as? ChatInterfaceController, controller.chatInteraction.chatLocation == .peer(peerId), controller.chatInteraction.mode == .history else {
                return false
            }
            controller.inheritAnalyticsContext(origin)
            controller.chatInteraction.update({ current in
                current.withoutSelectionState().updatedInterfaceState {
                    $0.withUpdatedForwardMessageIds(messageIds).withUpdatedInputState(comment ?? current.effectiveInput)
                }
            })
            return true
        }
        guard let controller = navigation.controller as? ChatInterfaceController else {
            return false
        }
        controller.inheritAnalyticsContext(origin)
        controller.chatInteraction.update({ $0.withoutSelectionState().updatedInterfaceState({ $0.withUpdatedForwardMessageIds(messageIds) }) })
        return true
    }
    hooks.hasChatController = { navigation, peerId in
        var existed = false
        navigation.enumerateControllers { controller, _ in
            if let controller = controller as? ChatInterfaceController, controller.chatInteraction.peerId == peerId {
                existed = true
            }
            return existed
        }
        return existed
    }
    hooks.inheritChatAnalyticsContext = { controller, origin in
        (controller as? ChatInterfaceController)?.inheritAnalyticsContext(origin)
    }
    hooks.canForwardMessageToPeer = { message, peer in
        message.possibilityForwardTo(peer)
    }
    hooks.forwardMessages = { messageIds, context, peerId, replyId, threadId, silent, atDate, sendAsPeerId, sendPaidMessageStars in
        Sender.forwardMessages(messageIds: messageIds, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, sendAsPeerId: sendAsPeerId, sendPaidMessageStars: sendPaidMessageStars)
    }
    hooks.enqueueMessage = { message, context, peerId in
        Sender.enqueue(message: message, context: context, peerId: peerId)
    }
    hooks.enqueueMedia = { media, context, peerId, replyId, threadId, silent, atDate in
        Sender.enqueue(media: media, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate)
    }
    ShareUIHooks.install(hooks)
}
