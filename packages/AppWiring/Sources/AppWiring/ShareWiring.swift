import AppAnalytics
import ChatCore
import ChatInputPanel
import ChatInputText
import ChatListUI
import EntertainmentUI
import FeatureScreensUI
import InputDataUI
import InputTextView
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme

func connectSharing() {
    ShareUIHooks.makeCommentAssistant = { context, presentation, origin, onMention in
        AppShareCommentAssistant(context: context, presentation: presentation, origin: origin, onMention: onMention)
    }
    ShareUIHooks.openForumTopic = { threadId, peerId, context, initialAction, isMonoforum, analyticsContext in
        ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: isMonoforum, analyticsContext: analyticsContext)
    }
}

private final class AppShareCommentAssistant: ShareCommentAssistant {
    private let emojiController: LoomScreenHost?
    private weak var commentField: LoomRichInputControl?
    private let context: any AccountContextProtocol
    private let emojiPanel = EmojiesPanel()
    private let contextChatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private let contextQuery = ChatContextQuerySubscription()
    private var currentCommentState = ChatTextInputState(), suggestions: ChatPresentationInputQueryResult?

    init(
        context: any AccountContextProtocol,
        presentation: TelegramPresentationTheme?,
        origin: AnalyticsContext,
        onMention: @escaping (String, [ChatTextInputAttribute]) -> Void
    ) {
        self.context = context
        self.emojiController = LoomScreens.controller("entertainment.emojies", context: context, native: ["panel": emojiPanel, "presentation": presentation as Any]) as? LoomScreenController
        self.emojiController?.analyticsContext = origin
        self.contextChatInteraction = ChatInteraction(chatLocation: .peer(EnginePeer.Id(0)), context: context)
        self.contextChatInteraction.inheritedAnalyticsContext = origin
        self.inputContextHelper = InputContextHelper(chatInteraction: contextChatInteraction)

        let interactions = EntertainmentInteractions(.emoji, peerId: EnginePeer.Id(0))
        interactions.sendEmoji = { [weak self] text, _ in self?.commentField?.insert(.init(string: text)) }
        interactions.sendAnimatedEmoji = { [weak self] sticker, _, _, _, _ in
            let file = sticker.file._parse()
            self?.commentField?.insert(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? "😀").fixed))
        }
        emojiPanel.update(with: interactions, chatInteraction: contextChatInteraction)

        contextChatInteraction.movePeerToInput = { [weak self] peer in
            guard let self, let updated = self.currentCommentState.replacingMention(with: peer) else { return }
            self.currentCommentState = updated
            self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updated) }
            onMention(updated.inputText, updated.attributes)
        }
    }

    func showEmoji(in view: any LoomPageView, field: String, anchor: String) {
        guard let emojiController else { return }
        commentField = LoomRichInputControl.find(in: view, id: field)
        LoomPopovers.show(emojiController, in: view, element: anchor)
    }

    func updateMentions(state: ChatTextInputState, groupPeerIds: [EnginePeer.Id], in view: any LoomPageView, anchor: LoomPresentationHost) {
        currentCommentState = state
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(state) }

        let applyResult: (ChatPresentationInputQueryResult?) -> Void = { [weak self, weak view, weak anchor] result in
            guard let self, let view, let anchor else { return }
            self.suggestions = result
            self.inputContextHelper.context(with: result, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: true)
        }

        guard let (range, types, _) = textInputStateContextQueryRangeAndType(state, includeContext: false), types.contains(.mention),
              let query = chatContextQueryForSearchMention(chatLocations: groupPeerIds.map { .peer($0) }, .mention(query: String(state.inputText[range]), includeRecent: false), currentQuery: contextQuery.current, context: context) else {
            contextQuery.cancel()
            applyResult(nil)
            return
        }
        contextQuery.subscribe(query) { [weak self] transform in applyResult(transform(self?.suggestions)) }
    }

    func clearMentions(in view: any LoomPageView, anchor: LoomPresentationHost, animated: Bool) {
        inputContextHelper.context(with: nil, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: animated)
    }

    func close() {
        emojiController?.closePopover()
        contextQuery.cancel()
    }
}
