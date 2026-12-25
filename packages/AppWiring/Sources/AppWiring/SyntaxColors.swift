import ChatCore
import ChatHistoryModel
import ChatUI
import Colors
import EntertainmentUI
import FeatureScreensUI
import Foundation
import InputDataUI
import InstantPageRendering
import LoomCore
import LoomUI
import PeerModerationUI
import Postbox
import StatisticsUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public extension AppHooks {
    static var history: ChatHistoryUIHooks {
        var hooks = ChatHistoryUIHooks()
        hooks.pushReactionPeerInfo = { pushProfile($0, $1, reaction: $2, origin: $3) }
        hooks.pushEditPeerInfo = { pushProfile($0, $1, editing: true) }
        hooks.generateSyntaxThemeParams = generateSyntaxThemeParams(_:bubbled:isIncoming:)
        hooks.codeSyntax = { text, range, language, message, isIncoming, bubbled, isDark, textColor, fontSize, codeSyntaxData, loadCodeSyntax in
            let length = (text as NSString).length
            guard let language, let language = CodeSyntax.language(language),
                  range.location >= 0, range.length > 0, range.length <= 64 * 1024,
                  range.location <= length, range.length <= length - range.location else { return [] }
            let themeKeys = generateSyntaxThemeParams(theme, bubbled: bubbled, isIncoming: isIncoming)
            let code = (text as NSString).substring(with: range)
            let theme = SyntaxterTheme(dark: isDark, textColor: textColor, textFont: LoomFont.code(fontSize), italicFont: LoomFont.italicMonospace(fontSize), mediumFont: LoomFont.semiboldMonospace(fontSize), themeKeys: themeKeys)
            let cachedData: CodeSyntaxResult?
            if let messageId = message?.id {
                let key = CodeSyntaxKey(messageId: messageId, range: range, language: language, code: code, theme: .init(dark: theme.dark, textColor: theme.textColor, textFont: theme.textFont, italicFont: theme.italicFont, mediumFont: theme.mediumFont))
                cachedData = codeSyntaxData[key]
                DispatchQueue.main.async { loadCodeSyntax(key, theme) }
            } else {
                cachedData = .init(highlight: CodeSyntax.cachedSyntax(code: code, language: language, theme: theme))
            }
            var parts: [(range: NSRange, color: PlatformColor)] = []
            if let highlight = cachedData?.highlight {
                CodeSyntax.apply(highlight, to: text, offset: range.location) { part, color in
                    parts.append((part, color))
                }
            }
            return parts
        }
        hooks.showChannelParticipant = { context, peerId, participant, analyticsContext, source in
            LoomScreens.present("channel.participant", context: context, state: ["peerId": .string(String(peerId.toInt64()))], native: ["participant": participant, "analyticsContext": analyticsContext as Any], source: source)
        }
        hooks.participantModerationMenuItems = channelParticipantModerationMenuItems(context:channel:member:participant:)
        hooks.showFragmentAdsInfo = { context, message, interactions, source in
            let menu = message.flatMap { message in interactions.map { SponsoredAdMenu(context: context, message: message, interactions: $0) } }
            LoomScreens.present("monetization.fragment_ads_info", context: context, native: ["hasAdMenu": menu != nil, "adMenu": menu as Any], source: source)
        }
        hooks.showTranslateModal = { context, from, toLang, text, entities, source, onToneChanged, translateEntireChat, analyticsContext in
            let options: (canBreak: Bool, rich: Bool, page: InstantPage?, entities: [MessageTextEntity])
            switch source {
            case let .richMessage(_, page): options = (true, true, page, entities)
            case .poll: options = (false, false, nil, entities)
            case .message, .selectedText: options = (true, false, nil, entities)
            case .transcription: options = (true, false, nil, [])
            }
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(text), "fromRevealed": .bool(!options.canBreak), "rich": .bool(options.rich), "dismissOnly": true],
                                native: ["entities": options.entities, "messageId": source.messageId as Any, "richMessagePage": options.page as Any, "onToneChanged": onToneChanged as Any, "translateEntireChat": translateEntireChat as Any, "analyticsContext": analyticsContext])
        }
        hooks.makeForwardMessagesObject = { ForwardMessagesObject($0, messages: $1, album: $2, getMessages: $3, analyticsContext: $4) }
        hooks.makeReactionsWindow = { context, peerId, selectedItems, picker, react, reactLarge in
            let selected = selectedItems.map { EmojiesSectionRowItem.SelectedItem(source: $0.source, style: $0.type) }
            let window: ReactionsWindowController
            switch picker {
            case let .reactions(tags):
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, reactLarge: reactLarge, orderedTags: tags)
            case .messageEffects:
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, moveTop: true, mode: .messageEffects)
            }
            return { slot in
                if let source = ChatReactionSlot.source(for: slot) { window.show(source) }
            }
        }
        hooks.messageNewReactions = { $0.newReactions(with: $1, isTags: $2) }
        return hooks
    }
}

public func generateSyntaxThemeParams(_ presentationTheme: TelegramPresentationTheme, bubbled: Bool, isIncoming: Bool) -> [String: PlatformColor] {
    let adjust: (PlatformColor) -> PlatformColor = presentationTheme.colors.isDark ? { $0.lighter(amount: 0.05) } : { $0.darker(amount: 0.15) }
    let textColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).text)
    let grayColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).grayText)
    let redColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).redUI)
    let greenColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).greenUI)
    let blueColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).link)
    let purpleColor = presentationTheme.colors.isDark ? adjust(presentationTheme.colors.peerAvatarVioletTop) : blueColor.darker(amount: 0.15)
    return [
        "comment": grayColor,
        "block-comment": grayColor,
        "prolog": grayColor,
        "doctype": grayColor,
        "cdata": grayColor,
        "punctuation": grayColor,
        "property": purpleColor,
        "tag": greenColor,
        "boolean": greenColor,
        "number": greenColor,
        "constant": redColor,
        "symbol": redColor,
        "deleted": redColor,
        "selector": redColor,
        "attr-name": redColor,
        "string": textColor,
        "char": purpleColor,
        "builtin": textColor,
        "inserted": greenColor,
        "operator": blueColor,
        "entity": blueColor,
        "url": blueColor,
        "atrule": textColor,
        "attr-value": blueColor,
        "keyword": blueColor,
        "function-definition": greenColor,
        "class-name": redColor
    ]
}
