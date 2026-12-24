import LoomCore; import QuartzCore
import InstantPageRendering
import SwiftSignalKit
import RichTextEditorViews
import ChatUI
import WalletUI
import WalletContext
import AppAnalytics
import InputDataUI
import InputView
import TelegramContext
import EntertainmentUI
import FeatureScreensUI
import TelegramTheme

private func makeChatInputWalletHooks() -> Any? {
    if #available(macOS 10.15, *) {
        AppActions.register(.chatInputWalletContext) { context, _ in
            return (context as! AccountContext).walletContext
        }
        AppActions.register(.chatInputPresentWalletSend) { context, input in
            let (walletContext, recipient, handlers, origin, region) = input
            let transferAnimation: WalletSendTransferAnimation? = handlers.transferAnimation.map { transferAnimation in
                return { (id: String, source: WalletSendTransferAnimationSource?) -> Bool in
                    return transferAnimation(id, source.flatMap { source in
                        return source.flightDiamond.flatMap { diamond in source.window.map { ChatWalletTransferFlightSource(diamond: diamond, window: $0, center: source.center, width: source.width) } }
                    })
                }
            }
            let presentation = origin.beginPresentation()
            let modal: ModalPresentable?
            switch recipient {
            case let .peer(peer):
                modal = LoomScreens.modal("wallet.send", context: context, native: ["wallet": walletContext, "peer": peer, "animation": transferAnimation as Any, "willStart": handlers.transferAnimationWillStart as Any, "completed": handlers.completed])
            case let .address(address):
                modal = LoomScreens.modal(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address)], native: ["wallet": walletContext])
            }
            guard let controller = modal else {
                presentation.end()
                return
            }
            controller.analyticsContext = origin
            (controller as? LoomScreenModal)?.screen.analyticsContext = origin
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                presentation.end()
            }
            LoomScreens.present(controller, for: context.window, source: region.map { .region($0) } ?? .automatic)
        }
        return ChatInputWalletHooks(normalizeTransferAddress: { address in
            WalletContext.transferAddress(from: address, preserveBounce: true)
        })
    }
    return nil
}

func swapEmojiQueryRange(_ input: ChatTextInputState) -> Range<String.Index>? {
    guard let (range, types, _) = textInputStateContextQueryRangeAndType(input, includeContext: false), types.contains(.swapEmoji) else { return nil }
    return range
}

func installChatInputUIHooks() {
    func matchesContext(_ predicate: (AuthorizedApplicationContext) -> Bool) -> Bool {
        var matched = false
        appDelegate?.enumerateApplicationContexts { if predicate($0) { matched = true } }
        return matched
    }
    let hooks = ChatInputUIHooks(bindEntertainment: { chat in
        EntertainmentPanel.binding(chat.context.bindings.entertainmentViewController)?.update(with: chat)
    }, wallet: makeChatInputWalletHooks(), highlightRichTextSyntax: { language, code, theme, completion in
        let presentationTheme = theme()
        let themeKeys = generateSyntaxThemeParams(presentationTheme, bubbled: false, isIncoming: false)
        let fontSize: CGFloat = 14
        let syntaxTheme = SyntaxterTheme(dark: presentationTheme.colors.isDark,
                                               textColor: presentationTheme.colors.text,
                                               textFont: LoomFont.code(fontSize),
                                               italicFont: LoomFont.italicMonospace(fontSize),
                                               mediumFont: LoomFont.semiboldMonospace(fontSize),
                                               themeKeys: themeKeys)
        CodeSyntax.syntax(code: code, language: language, theme: syntaxTheme) { highlighted in
            guard let highlighted else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }
            let tokens = highlighted.spans.map { RichTextSyntaxToken(range: $0.range, color: $0.color) }
            DispatchQueue.main.async {
                completion(tokens)
            }
        }
    }, isEntertainmentSidebarAvailable: { window in
        matchesContext { $0.isEntertainmentSidebarAvailable(in: window) }
    }, updateEntertainmentSidebar: { animated in
        appDelegate?.enumerateApplicationContexts { applicationContext in
            applicationContext.focusEntertainmentSidebar(FastSettings.sidebarShown, animated: animated)
        }
    }, isEntertainmentSidebarVisible: { window in
        matchesContext { $0.isEntertainmentSidebarVisible(in: window) }
    })
    ChatInputUIHooks.install(hooks)
}
