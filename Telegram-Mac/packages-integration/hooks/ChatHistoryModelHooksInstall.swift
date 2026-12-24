import TelegramUtils
import ChatHistoryModel
import ChatUI
import FeatureScreensUI
import TelegramTheme
import ChatMessageContent
import HiddenChats
import InputDataUI
import LocalAnimations
import TelegramMedia

func installChatHistoryModelHooks() {
    ChatHistoryModelHooks.install(ChatHistoryModelHooks(showAboutCocoonModal: { context in
        guard let context = context as? AccountContext else { return }
        showAboutCocoonModal(context: context)
    }, getChatInterfaceTempState: { context, peerId, threadId in
        guard let context = context as? AccountContext else { return nil }
        return context.getChatInterfaceTempState(peerId, threadId: threadId)
    }, textInputStateContextQueryRange: { inputState, includeContext in
        if let (range, types, additionalRange) = textInputStateContextQueryRangeAndType(inputState, includeContext: includeContext) {
            return (range, ChatInputContextQueryTypes(rawValue: types.rawValue), additionalRange)
        }
        return nil
    }, replaceEmojis: { text, literalRanges in
        text.emojiShortcutReplacements(skipping: literalRanges)
    }, interactiveDiceEmojis: { appConfiguration in
        InteractiveEmojiConfiguration.with(appConfiguration: appConfiguration).emojis
    }, filterVisibleMessages: { account, messages in
        let visibility = HiddenChatsContext.context(for: account).current
        return messages.filter { visibility.isVisible($0) }
    }, expiredStoryMonochromeFile: {
        LocalAnimatedSticker.expired_story.monochromeFile
    }, lockdownGeneration: {
        LockdownContentPolicy.generation
    }, effectiveAutoplayMedia: {
        LockdownContentPolicy.restrictsAutomaticMedia ? LockdownContentPolicy.stillAutoplay : $0
    }, isDownloable: { $0.isDownloable($1) }, toast: { LoomAppUI.toast($0, for: $1.window) }))
}
