import Foundation
import AppAnalytics
import ChatCore
import InputView
import LoomAppKit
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


public extension AppAction where Input == ((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), Output == LoomScreenHost? {
    static var chatInputMakeEmojiPicker: Self { .init("chatInput.makeEmojiPicker") }
}

public extension AppAction where Input == (AnalyticsContext, (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), Output == LoomScreenHost? {
    static var chatInputMakeEmojiPickerWithContext: Self { .init("chatInput.makeEmojiPickerWithContext") }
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

    public static func makeEmojiPickerObserved(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext, sendAnimatedEmoji: @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, sendEmoji: @escaping (String, CGRect?) -> Void) -> LoomScreenHost? {
        withPresentation(context, analyticsContext) { origin in
            let animated: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void = { sticker, gift, collection, index, rect in
                withPresentation(context, origin) { _ in sendAnimatedEmoji(sticker, gift, collection, index, rect) }
            }
            let plain: (String, CGRect?) -> Void = { emoji, rect in
                withPresentation(context, origin) { _ in sendEmoji(emoji, rect) }
            }
            if AppActions.isRegistered(.chatInputMakeEmojiPickerWithContext) {
                return AppActions.perform(.chatInputMakeEmojiPickerWithContext, context, (origin, animated, plain)) ?? nil
            }
            origin.scope?.exclude()
            let unresolved = Analytics.shared.unresolvedContext()
            let presentation = unresolved.beginPresentation()
            defer { presentation.end() }
            let controller = AppActions.perform(.chatInputMakeEmojiPicker, context, (animated, plain)) ?? nil
            controller?.analyticsContext = unresolved
            return controller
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
    public let makeEntertainmentsPopover: (ChatInteraction) -> LoomScreenHost
    public let wallet: Any?
    public let highlightRichTextSyntax: (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void
    public let isEntertainmentSidebarAvailable: (AnyObject?) -> Bool
    public let isEntertainmentSidebarVisible: (AnyObject?) -> Bool
    public let updateEntertainmentSidebar: (Bool) -> Void

    public init(makeEntertainmentsPopover: @escaping (ChatInteraction) -> LoomScreenHost,
                wallet: Any?,
                highlightRichTextSyntax: @escaping (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void,
                isEntertainmentSidebarAvailable: @escaping (AnyObject?) -> Bool,
                updateEntertainmentSidebar: @escaping (Bool) -> Void,
                isEntertainmentSidebarVisible: @escaping (AnyObject?) -> Bool = { _ in false }) {
        self.makeEntertainmentsPopover = makeEntertainmentsPopover
        self.wallet = wallet
        self.highlightRichTextSyntax = highlightRichTextSyntax
        self.isEntertainmentSidebarAvailable = isEntertainmentSidebarAvailable
        self.updateEntertainmentSidebar = updateEntertainmentSidebar
        self.isEntertainmentSidebarVisible = isEntertainmentSidebarVisible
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
        makeEntertainmentsPopover: { _ in LoomScreenHost() }, wallet: nil,
        highlightRichTextSyntax: { _, _, _, completion in completion(nil) },
        isEntertainmentSidebarAvailable: { _ in false }, updateEntertainmentSidebar: { _ in }
    )
}
