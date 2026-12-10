import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import InAppSettings
import ChatHistoryModel
import AppAnalytics
import ChatUI
import AboutFeatureUI
import EntertainmentUI
import TelegramTheme
import AlertsUI
import EmojiReplacements
import DiceCache
import HiddenChats
import LocalAnimations
import MessageTextUtils
import Translate

func installChatHistoryModelHooks() {
    ChatHistoryModelHooks.install(ChatHistoryModelHooks(applyMessageEntities: { attributes, text, message, context, fontSize, openInfo, textColor, linkColor, monospacedPre, monospacedCode, isDark, bubbled in
        guard let context = context as? AccountContext else {
            return NSAttributedString(string: text)
        }
        return ChatMessageEntities.applyMessageEntities(with: attributes, for: text, message: message, context: context, fontSize: fontSize, openInfo: openInfo, textColor: textColor, linkColor: linkColor, monospacedPre: monospacedPre, monospacedCode: monospacedCode, isDark: isDark, bubbled: bubbled)
    }, showAboutCocoonModal: { context in
        guard let context = context as? AccountContext else {
            return
        }
        showAboutCocoonModal(context: context)
    }, getChatInterfaceTempState: { context, peerId, threadId in
        guard let context = context as? AccountContext else {
            return nil
        }
        return context.getChatInterfaceTempState(peerId, threadId: threadId)
    }, isLite: { key in
        return isLite(key)
    }, textInputStateContextQueryRange: { inputState, includeContext in
        if let (range, types, additionalRange) = textInputStateContextQueryRangeAndType(inputState, includeContext: includeContext) {
            return (range, ChatInputContextQueryTypes(rawValue: types.rawValue), additionalRange)
        }
        return nil
    }, makeEmojiPicker: { context, sendAnimatedEmoji, sendEmoji in
        guard let context = context as? AccountContext else {
            return nil
        }
        let panel = EmojiesPanel()
        let emojis = EmojiesController(context, panel: panel, ignorePremium: true)
        emojis?.analyticsScreen = .appEmojiPicker
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        interactions.sendAnimatedEmoji = sendAnimatedEmoji
        interactions.sendEmoji = sendEmoji
        panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return emojis
    }, peerNameColor: { index in
        return theme.chat.peerName(index)
    }, peerIsForum: { peer in
        return peer.isForum
    }, verifyAlert: { window, information, ok, success in
        verifyAlert_button(for: window, information: information, ok: ok, successHandler: { _ in
            success()
        })
    }, replaceEmojis: { attributed, literalRanges in
        attributed.stringEmojiReplacements(skipping: literalRanges)
    }, interactiveDiceEmojis: { appConfiguration in
        InteractiveEmojiConfiguration.with(appConfiguration: appConfiguration).emojis
    }, filterVisibleMessages: { account, messages in
        let visibility = HiddenChatsContext.context(for: account).current
        return messages.filter { visibility.isVisible($0) }
    }, expiredStoryMonochromeFile: {
        LocalAnimatedSticker.expired_story.monochromeFile
    }, messageReplyQuoteText: { quote in
        messageReplyQuoteText(quote)
    }, replyChatListText: { account, message, isPremium, innerSubject in
        chatListText(account: account, for: message, isPremium: isPremium, isReplied: true, innerSubject: innerSubject)
    }, normalizeLanguageCode: { code in
        Translate.normalizeLanguageCode(code)
    }, detectLanguage: { text in
        Translate.detectLanguage(for: text)
    }))
}
