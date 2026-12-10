import Cocoa
import InstantPageRendering
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import RichTextEditorViews
import RichTextEditorCore
import ChatUI
import WalletUI
import WalletContext
import AppAnalytics
import InputDataUI
import InAppSettings
import TelegramContext
import EntertainmentUI
import ShareUI
import TranslateUI
import TelegramTheme

extension ChatControllerView: @retroactive ChatInputControllerView {

}

private func mapChatInputStickerPackPreviewSource(_ source: ChatInputStickerPackPreviewSource) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(reference):
        return .stickers(reference)
    case let .emoji(reference):
        return .emoji(reference)
    }
}

private func mapChatInputInAppLink(_ value: Any?) -> ChatInputInAppLink? {
    guard let value = value as? inAppLink else {
        return nil
    }
    switch value {
    case let .external(link, confirm):
        return .external(link: link, confirm)
    default:
        return .other
    }
}

private func makeChatInputWalletHooks() -> Any? {
    if #available(macOS 10.15, *) {
        AppActions.register(.chatInputWalletContext) { context, _ in
            return (context as! AccountContext).walletContext
        }
        let makeController: (any AccountContextProtocol, any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers) -> ModalViewController? = { context, walletContext, recipient, handlers in
            let transferAnimation: WalletSendTransferAnimation? = handlers.transferAnimation.map { transferAnimation in
                return { (id: String, source: WalletSendTransferAnimationSource?) -> Bool in
                    return transferAnimation(id, source.flatMap { source in
                        return source.window.map { ChatWalletTransferFlightSource(diamond: source.diamond, window: $0, center: source.center, width: source.width) }
                    })
                }
            }
            switch recipient {
            case let .peer(peer):
                return WalletSendController(context: context as! AccountContext, walletContext: walletContext as! WalletContext, peer: peer, transferAnimation: transferAnimation, transferAnimationWillStart: handlers.transferAnimationWillStart, completed: handlers.completed)
            case let .address(address):
                return WalletSendController(context: context as! AccountContext, walletContext: walletContext as! WalletContext, initialAddress: address)
            }
        }
        AppActions.register(.chatInputMakeWalletSendController) { context, input in
            let (walletContext, recipient, handlers) = input
            return makeController(context, walletContext, recipient, handlers)
        }
        AppActions.register(.chatInputMakeWalletSendControllerWithContext) { context, input in
            let (walletContext, peer, handlers, analyticsContext) = input
            guard let controller = makeController(context, walletContext, peer, handlers) else {
                return nil
            }
            controller.analyticsContext = analyticsContext
            if let controller = controller as? LoomModalController {
                controller.screen.analyticsContext = analyticsContext
            }
            return controller
        }
        return ChatInputWalletHooks(normalizeTransferAddress: { address in
            WalletContext.transferAddress(from: address, preserveBounce: true)
        })
    }
    return nil
}

func installChatInputUIHooks() {
    AppActions.register(.chatInputMakeSuggestPostPanelModel) { context, data in
        return SuggestPostPanelModel(data: data, context: context as! AccountContext)
    }
    AppActions.register(.chatInputMakeUrlPreviewModel) { context, input in
        let (webpage, url) = input
        return ChatUrlPreviewModel(context: context as! AccountContext, webpage: webpage, url: url)
    }
    AppActions.register(.chatInputMakeEditMessageModel) { context, editState in
        return EditMessageModel(state: editState, context: context as! AccountContext)
    }
    AppActions.register(.chatInputMakeForwardPanelModel) { context, input in
        let (forwardMessages, hideNames) = input
        return ForwardPanelModel(forwardMessages: forwardMessages, hideNames: hideNames, context: context as! AccountContext)
    }
    AppActions.register(.chatInputMakeForwardMessagesModal) { context, messages in
        return ShareModalController(ForwardMessagesObject(context as! AccountContext, messages: messages, emptyPerformOnClose: true))
    }
    AppActions.register(.chatInputMakeTranslateModal) { context, input in
        let (from, toLang, draft, onUse, onSend) = input
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: draft.inputText, entities: draft.messageTextEntities(), draft: draft, onUse: onUse, onSend: onSend)
    }
    AppActions.register(.chatInputMakeTranslateModalWithContext) { context, input in
        let (from, toLang, draft, alwaysUsePeerId, analyticsContext, onUse, onSend) = input
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: draft.inputText, entities: draft.messageTextEntities(), draft: draft, onUse: onUse, onSend: onSend, alwaysUsePeerId: alwaysUsePeerId, analyticsContext: analyticsContext)
    }
    AppActions.register(.chatInputMakeRichTranslateModal) { context, input in
        let (from, toLang, text, entities, richBlocks, onUseRich) = input
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, richBlocks: richBlocks, onUseRich: onUseRich)
    }
    AppActions.register(.chatInputMakeRichTranslateModalWithContext) { context, input in
        let (from, toLang, text, entities, blocks, analyticsContext, onUse) = input
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, richBlocks: blocks, onUseRich: onUse, analyticsContext: analyticsContext)
    }
    AppActions.register(.chatInputMakeStickerPackPreview) { context, input in
        let (peerId, references) = input
        return StickerPackPreviewModalController(context as! AccountContext, peerId: peerId, references: references.map(mapChatInputStickerPackPreviewSource))
    }
    AppActions.register(.chatInputMakeEmojiPicker) { context, input in
        let (sendAnimatedEmoji, sendEmoji) = input
        let context = context as! AccountContext
        let panel = EmojiesPanel()
        let emojis = EmojiesController(context, panel: panel, ignorePremium: true, glassSurface: true)
        emojis?.analyticsScreen = .appEmojiPicker
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        interactions.sendAnimatedEmoji = sendAnimatedEmoji
        interactions.sendEmoji = sendEmoji
        panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return emojis
    }
    AppActions.register(.chatInputMakeEmojiPickerWithContext) { context, input in
        let (analyticsContext, sendAnimatedEmoji, sendEmoji) = input
        let context = context as! AccountContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let panel = EmojiesPanel()
        let emojis = EmojiesController(context, panel: panel, ignorePremium: true, glassSurface: true)
        emojis?.analyticsContext = origin
        emojis?.analyticsScreen = .appEmojiPicker
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        interactions.sendAnimatedEmoji = sendAnimatedEmoji
        interactions.sendEmoji = sendEmoji
        let chatInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        chatInteraction.inheritedAnalyticsContext = origin
        panel.update(with: interactions, chatInteraction: chatInteraction)
        return emojis
    }
    let hooks = ChatInputUIHooks(makeEntertainmentsPopover: { chatInteraction in
        if chatInteraction.presentation.state == .editing || chatInteraction.mode.customChatLink != nil {
            let panel = EmojiesPanel()
            if let emoji = EmojiesController(chatInteraction.context, panel: panel, glassSurface: true) {
                emoji.analyticsScreen = .chatInputEmoji
                if let interactions = chatInteraction.context.bindings.entertainmentViewController.interactions {
                    panel.update(with: interactions, chatInteraction: chatInteraction)
                }
                return emoji
            }
        }
        let controller = chatInteraction.context.bindings.entertainmentViewController
        controller.update(with: chatInteraction)
        return controller
    }, wallet: makeChatInputWalletHooks(), getAudioPlayer: { context in
        return (context as? AccountContext)?.sharedContext.getAudioPlayer()
    }, resolveInAppLink: { value in
        return mapChatInputInAppLink(value)
    }, highlightRichTextSyntax: { language, code, theme, completion in
        let presentationTheme = theme()
        let themeKeys = generateSyntaxThemeParams(presentationTheme, bubbled: false, isIncoming: false)
        let fontSize: CGFloat = 14
        let syntaxTheme = SyntaxterTheme(dark: presentationTheme.colors.isDark,
                                               textColor: presentationTheme.colors.text,
                                               textFont: .code(fontSize),
                                               italicFont: .italicMonospace(fontSize),
                                               mediumFont: .semiboldMonospace(fontSize),
                                               themeKeys: themeKeys)
        CodeSyntax.syntax(code: code, language: language, theme: syntaxTheme) { highlighted in
            guard let highlighted else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }
            var tokens: [RichTextSyntaxToken] = []
            highlighted.enumerateAttribute(.foregroundColor, in: NSMakeRange(0, highlighted.length), options: []) { value, range, _ in
                if let color = value as? NSColor {
                    tokens.append(RichTextSyntaxToken(range: range, color: color))
                }
            }
            DispatchQueue.main.async {
                completion(tokens)
            }
        }
    }, isEntertainmentSidebarAvailable: { window in
        var result = false
        appDelegate?.enumerateApplicationContexts { applicationContext in
            if applicationContext.isEntertainmentSidebarAvailable(in: window) {
                result = true
            }
        }
        return result
    }, updateEntertainmentSidebar: { animated in
        appDelegate?.enumerateApplicationContexts { applicationContext in
            applicationContext.focusEntertainmentSidebar(FastSettings.sidebarShown, animated: animated)
        }
    }, isEntertainmentSidebarVisible: { window in
        var result = false
        appDelegate?.enumerateApplicationContexts { applicationContext in
            if applicationContext.isEntertainmentSidebarVisible(in: window) {
                result = true
            }
        }
        return result
    })
    ChatInputUIHooks.install(hooks)
}
