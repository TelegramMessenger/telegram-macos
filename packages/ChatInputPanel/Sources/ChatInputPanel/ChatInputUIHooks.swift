import Foundation
import AppAnalytics
import ChatCore
import InputView
import PlatformServices
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import RichTextEditorViews
import RichTextEditorCore
import InputDataUI

@available(macOS 10.15, *)
public extension AppAction where Input == Void, Output == (any ChatWalletContext)? {
    static var chatInputWalletContext: Self { .init("chatInput.walletContext") }
}


public enum ChatInputAppActions {
    private static func withPresentation<T>(_ context: any AccountContextProtocol, _ inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
        let presentation = current.beginPresentation()
        defer { presentation.end() }
        return body(current)
    }

    public static func presentTranslation(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ draft: ChatTextInputState, alwaysUsePeerId: PeerId?, analyticsContext: AnalyticsContext, onUse: @escaping (ChatTextInputState) -> Void, onSend: @escaping (ChatTextInputState) -> Void, source: LoomModalSource) {
        withPresentation(context, analyticsContext) { origin in
            func guarded(_ callback: @escaping (ChatTextInputState) -> Void) -> (ChatTextInputState) -> Void {
                { translated in
                    withPresentation(context, origin) { current in
                        callback(current.isExcluded || current.scope?.isValid != true ? translated.excludingAnalytics : translated)
                    }
                }
            }
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(draft.inputText)], native: ["entities": draft.messageTextEntities(), "draft": draft, "alwaysUsePeerId": alwaysUsePeerId as Any, "analyticsContext": origin, "onUse": guarded(onUse), "onSend": guarded(onSend)], source: source)
        }
    }

    public static func presentRichTranslation(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ text: String, _ entities: [MessageTextEntity], _ blocks: [Block], analyticsContext: AnalyticsContext, onUse: @escaping ([Block], AnalyticsContext) -> Void) {
        withPresentation(context, analyticsContext) { origin in
            let use: ([Block]) -> Void = { translated in
                withPresentation(context, origin) { onUse(translated, $0) }
            }
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(text)], native: ["entities": entities, "richBlocks": blocks, "analyticsContext": origin, "onUseRich": use])
        }
    }

}

@available(macOS 10.15, *)
public struct ChatInputWalletHooks {
    public var normalizeTransferAddress: (String) -> String?

    public init(normalizeTransferAddress: @escaping (String) -> String? = { _ in nil }) {
        self.normalizeTransferAddress = normalizeTransferAddress
    }
}

public struct ChatInputUIHooks {
    public static var bindAudio: (any AccountContextProtocol, @escaping (String) -> MediaResource?, @escaping (String) -> Void) -> (key: String, close: () -> Void) = { _, _, _ in ("", {}) }
    public let bindEntertainment: (ChatInteraction) -> Void
    public let wallet: Any?
    public let highlightRichTextSyntax: (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void
    public let isEntertainmentSidebarAvailable: (PlatformWindow?) -> Bool
    public let isEntertainmentSidebarVisible: (PlatformWindow?) -> Bool
    public let updateEntertainmentSidebar: (Bool) -> Void

    public init(bindEntertainment: @escaping (ChatInteraction) -> Void,
                wallet: Any?,
                highlightRichTextSyntax: @escaping (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void,
                isEntertainmentSidebarAvailable: @escaping (PlatformWindow?) -> Bool,
                updateEntertainmentSidebar: @escaping (Bool) -> Void,
                isEntertainmentSidebarVisible: @escaping (PlatformWindow?) -> Bool = { _ in false }) {
        (self.bindEntertainment, self.wallet) = (bindEntertainment, wallet)
        self.highlightRichTextSyntax = highlightRichTextSyntax
        (self.isEntertainmentSidebarAvailable, self.isEntertainmentSidebarVisible) = (isEntertainmentSidebarAvailable, isEntertainmentSidebarVisible)
        self.updateEntertainmentSidebar = updateEntertainmentSidebar
    }

    @available(macOS 10.15, *)
    public var walletHooks: ChatInputWalletHooks { wallet as! ChatInputWalletHooks }

    private static var _shared: ChatInputUIHooks?

    public static var isInstalled: Bool { _shared != nil }

    public static var shared: ChatInputUIHooks {
        if let value = _shared { return value }
        assertionFailure("ChatInputUIHooks.install must be called before the chat input is used")
        return .placeholder
    }

    public static func install(_ hooks: ChatInputUIHooks) {
        assert(Thread.isMainThread, "ChatInputUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = ChatInputUIHooks(
        bindEntertainment: { _ in }, wallet: nil,
        highlightRichTextSyntax: { _, _, _, completion in completion(nil) },
        isEntertainmentSidebarAvailable: { _ in false }, updateEntertainmentSidebar: { _ in }
    )
}
