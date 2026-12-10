import Cocoa
import AppAnalytics
import InputView
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import AudioPlayerCore
import ChatHistoryModel
import RichTextEditorViews
import RichTextEditorCore
import TelegramMedia

public protocol ChatInputControllerView: NSView {
    var inputView: ChatInputView { get }
}

public enum ChatInputInAppLink {
    case external(link: String, Bool)
    case other
}

public enum ChatInputStickerPackPreviewSource : Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)
}

@available(macOS 10.15, *)
public extension AppAction where Input == Void, Output == (any ChatWalletContext)? {
    static var chatInputWalletContext: Self { .init("chatInput.walletContext") }
}

@available(macOS 10.15, *)
public extension AppAction where Input == (any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers), Output == ModalViewController? {
    static var chatInputMakeWalletSendController: Self { .init("chatInput.makeWalletSendController") }
}

@available(macOS 10.15, *)
public extension AppAction where Input == (any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers, AnalyticsContext), Output == ModalViewController? {
    static var chatInputMakeWalletSendControllerWithContext: Self { .init("chatInput.makeWalletSendControllerWithContext") }
}

@available(macOS 10.15, *)
public enum ChatInputWalletAppActions {
    public static func makeWalletSendControllerObserved(_ context: any AccountContextProtocol, _ walletContext: any ChatWalletContext, _ recipient: ChatWalletSendRecipient, _ handlers: ChatWalletSendHandlers, analyticsContext: AnalyticsContext) -> ModalViewController? {
        let presentation = analyticsContext.beginPresentation()
        let made: ModalViewController?
        if AppActions.isRegistered(.chatInputMakeWalletSendControllerWithContext) {
            made = AppActions.perform(.chatInputMakeWalletSendControllerWithContext, context, (walletContext, recipient, handlers, analyticsContext)) ?? nil
        } else {
            made = AppActions.perform(.chatInputMakeWalletSendController, context, (walletContext, recipient, handlers)) ?? nil
        }
        guard let controller = made else {
            presentation.end()
            return nil
        }
        controller.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            presentation.end()
        }
        return controller
    }
}

public extension AppAction where Input == ChatInterfaceState.ChannelSuggestPost, Output == ChatAccessoryModel {
    static var chatInputMakeSuggestPostPanelModel: Self { .init("chatInput.makeSuggestPostPanelModel") }
}

public extension AppAction where Input == (TelegramMediaWebpage, String), Output == ChatAccessoryModel {
    static var chatInputMakeUrlPreviewModel: Self { .init("chatInput.makeUrlPreviewModel") }
}

public extension AppAction where Input == ChatEditState, Output == ChatAccessoryModel {
    static var chatInputMakeEditMessageModel: Self { .init("chatInput.makeEditMessageModel") }
}

public extension AppAction where Input == ([Message], Bool), Output == ChatAccessoryModel {
    static var chatInputMakeForwardPanelModel: Self { .init("chatInput.makeForwardPanelModel") }
}

public extension AppAction where Input == [Message], Output == ModalViewController? {
    static var chatInputMakeForwardMessagesModal: Self { .init("chatInput.makeForwardMessagesModal") }
}

public extension AppAction where Input == (String?, String, ChatTextInputState, (NSAttributedString) -> Void, (NSAttributedString) -> Void), Output == ModalViewController? {
    static var chatInputMakeTranslateModal: Self { .init("chatInput.makeTranslateModal") }
}

public extension AppAction where Input == (String?, String, ChatTextInputState, PeerId?, AnalyticsContext, (NSAttributedString) -> Void, (NSAttributedString) -> Void), Output == ModalViewController? {
    static var chatInputMakeTranslateModalWithContext: Self { .init("chatInput.makeTranslateModalWithContext") }
}

public extension AppAction where Input == (String?, String, String, [MessageTextEntity], [Block], ([Block]) -> Void), Output == ModalViewController? {
    static var chatInputMakeRichTranslateModal: Self { .init("chatInput.makeRichTranslateModal") }
}

public extension AppAction where Input == (String?, String, String, [MessageTextEntity], [Block], AnalyticsContext, ([Block]) -> Void), Output == ModalViewController? {
    static var chatInputMakeRichTranslateModalWithContext: Self { .init("chatInput.makeRichTranslateModalWithContext") }
}

public extension AppAction where Input == (PeerId?, [ChatInputStickerPackPreviewSource]), Output == ModalViewController? {
    static var chatInputMakeStickerPackPreview: Self { .init("chatInput.makeStickerPackPreview") }
}

public extension AppAction where Input == ((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), Output == ViewController? {
    static var chatInputMakeEmojiPicker: Self { .init("chatInput.makeEmojiPicker") }
}

public extension AppAction where Input == (AnalyticsContext, (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), Output == ViewController? {
    static var chatInputMakeEmojiPickerWithContext: Self { .init("chatInput.makeEmojiPickerWithContext") }
}

public enum ChatInputAppActions {
    public static func makeTranslateModalObserved(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ draft: ChatTextInputState, alwaysUsePeerId: PeerId?, analyticsContext: AnalyticsContext, onUse: @escaping (NSAttributedString) -> Void, onSend: @escaping (NSAttributedString) -> Void) -> ModalViewController? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        func guarded(_ callback: @escaping (NSAttributedString) -> Void) -> (NSAttributedString) -> Void {
            return { translated in
                let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                let presentation = current.beginPresentation()
                defer { presentation.end() }
                callback(current.isExcluded || current.scope?.isValid != true ? chatInputTextExcludingAnalytics(translated) : translated)
            }
        }
        if AppActions.isRegistered(.chatInputMakeTranslateModalWithContext) {
            return AppActions.perform(.chatInputMakeTranslateModalWithContext, context, (from, toLang, draft, alwaysUsePeerId, origin, guarded(onUse), guarded(onSend))) ?? nil
        } else {
            return AppActions.perform(.chatInputMakeTranslateModal, context, (from, toLang, draft, guarded(onUse), guarded(onSend))) ?? nil
        }
    }

    public static func makeRichTranslateModalObserved(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ text: String, _ entities: [MessageTextEntity], _ blocks: [Block], analyticsContext: AnalyticsContext, onUse: @escaping ([Block], AnalyticsContext) -> Void) -> ModalViewController? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        func guarded(_ origin: AnalyticsContext) -> ([Block]) -> Void {
            return { blocks in
                let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                let presentation = current.beginPresentation()
                defer { presentation.end() }
                onUse(blocks, current)
            }
        }
        if AppActions.isRegistered(.chatInputMakeRichTranslateModalWithContext) {
            return AppActions.perform(.chatInputMakeRichTranslateModalWithContext, context, (from, toLang, text, entities, blocks, origin, guarded(origin))) ?? nil
        } else {
            let unresolved = Analytics.shared.unresolvedContext()
            let presentation = unresolved.beginPresentation()
            defer { presentation.end() }
            return AppActions.perform(.chatInputMakeRichTranslateModal, context, (from, toLang, text, entities, blocks, guarded(unresolved))) ?? nil
        }
    }

    public static func makeEmojiPickerObserved(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext, sendAnimatedEmoji: @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, sendEmoji: @escaping (String, CGRect?) -> Void) -> ViewController? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let animated: (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void = { sticker, gift, collection, index, rect in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            sendAnimatedEmoji(sticker, gift, collection, index, rect)
        }
        let plain: (String, CGRect?) -> Void = { emoji, rect in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            sendEmoji(emoji, rect)
        }
        if AppActions.isRegistered(.chatInputMakeEmojiPickerWithContext) {
            return AppActions.perform(.chatInputMakeEmojiPickerWithContext, context, (origin, animated, plain)) ?? nil
        } else {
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
    public var normalizeTransferAddress: (String) -> String? = { _ in nil }

    public init(normalizeTransferAddress: @escaping (String) -> String? = { _ in nil }) {
        self.normalizeTransferAddress = normalizeTransferAddress
    }
}

public struct ChatInputUIHooks {
    public let makeEntertainmentsPopover: (ChatInteraction) -> ViewController
    public let wallet: Any?
    public let getAudioPlayer: ((any AccountContextProtocol)?) -> APController?
    public let resolveInAppLink: (Any?) -> ChatInputInAppLink?
    public let highlightRichTextSyntax: (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void
    public let isEntertainmentSidebarAvailable: (NSWindow?) -> Bool
    public let isEntertainmentSidebarVisible: (NSWindow?) -> Bool
    public let updateEntertainmentSidebar: (Bool) -> Void

    public init(makeEntertainmentsPopover: @escaping (ChatInteraction) -> ViewController,
                wallet: Any?,
                getAudioPlayer: @escaping ((any AccountContextProtocol)?) -> APController?,
                resolveInAppLink: @escaping (Any?) -> ChatInputInAppLink?,
                highlightRichTextSyntax: @escaping (String, String, @escaping () -> TelegramPresentationTheme, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void,
                isEntertainmentSidebarAvailable: @escaping (NSWindow?) -> Bool,
                updateEntertainmentSidebar: @escaping (Bool) -> Void,
                isEntertainmentSidebarVisible: @escaping (NSWindow?) -> Bool = { _ in false }) {
        self.makeEntertainmentsPopover = makeEntertainmentsPopover
        self.wallet = wallet
        self.getAudioPlayer = getAudioPlayer
        self.resolveInAppLink = resolveInAppLink
        self.highlightRichTextSyntax = highlightRichTextSyntax
        self.isEntertainmentSidebarAvailable = isEntertainmentSidebarAvailable
        self.updateEntertainmentSidebar = updateEntertainmentSidebar
        self.isEntertainmentSidebarVisible = isEntertainmentSidebarVisible
    }

    @available(macOS 10.15, *)
    public var walletHooks: ChatInputWalletHooks {
        return wallet as! ChatInputWalletHooks
    }

    private static var _shared: ChatInputUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ChatInputUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChatInputUIHooks.install must be called before the chat input is used")
        return .placeholder
    }

    public static func install(_ hooks: ChatInputUIHooks) {
        assert(Thread.isMainThread, "ChatInputUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = ChatInputUIHooks(makeEntertainmentsPopover: { _ in
        ViewController()
    }, wallet: nil, getAudioPlayer: { _ in
        nil
    }, resolveInAppLink: { _ in
        nil
    }, highlightRichTextSyntax: { _, _, _, completion in
        completion(nil)
    }, isEntertainmentSidebarAvailable: { _ in
        false
    }, updateEntertainmentSidebar: { _ in
    })
}
