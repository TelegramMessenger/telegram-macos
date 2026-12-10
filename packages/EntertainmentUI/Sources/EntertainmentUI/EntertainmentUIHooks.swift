import Cocoa
import AppAnalytics
import InputView
import LoomCore
import LoomUI
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import ChatModeTypes

public enum EntertainmentStickerPackPreviewSource: Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)
}

public enum EntertainmentPreviewKind {
    case gif
    case animatedSticker
    case sticker
}

public struct EntertainmentStickerImage {
    public let url: URL
    public let dimensions: PixelDimensions

    public init(url: URL, dimensions: PixelDimensions) {
        self.url = url
        self.dimensions = dimensions
    }
}

public extension AppAction where Input == (String, AnalyticsContext), Output == Void {
    static var entertainmentShareLink: Self { .init("entertainment.shareLink") }
}

public extension AppAction where Input == PeerId, Output == any ChatInteractionProtocol {
    static var entertainmentMakeChatInteraction: Self { .init("entertainment.makeChatInteraction") }
}

public extension AppAction where Input == Void, Output == (any ChatInteractionProtocol)? {
    static var entertainmentCurrentChatInteraction: Self { .init("entertainment.currentChatInteraction") }
}

public extension AppAction where Input == Void, Output == InputSources {
    static var entertainmentInputSource: Self { .init("entertainment.inputSource") }
}

public extension AppAction where Input == (PeerId?, [EntertainmentStickerPackPreviewSource]), Output == ModalViewController? {
    static var entertainmentMakeStickerPackPreview: Self { .init("entertainment.makeStickerPackPreview") }
}

public extension AppAction where Input == (Window, AnalyticsContext, AnalyticsStickerJourney?, ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, (EntertainmentStickerImage) -> Void), Output == Void {
    static var entertainmentMakeStickerImage: Self { .init("entertainment.makeStickerImage") }
}

public extension AppAction where Input == AnalyticsContext?, Output == Void {
    static var entertainmentOpenStickersBot: Self { .init("entertainment.openStickersBot") }
}

public enum EntertainmentDiceEmojiSource {
    case statusSmall
    case status
    case reactionsSmall(Int)
    case reactions(Int)
}

public extension AppAction where Input == EntertainmentDiceEmojiSource, Output == Signal<ItemCollectionsView, NoError> {
    static var entertainmentDiceEmojies: Self { .init("entertainment.diceEmojies") }
}

public extension AppAction where Input == Void, Output == Signal<AvailableReactions?, NoError> {
    static var entertainmentReactionsState: Self { .init("entertainment.reactionsState") }
}

public extension AppAction where Input == MessageReaction.Reaction, Output == Void {
    static var entertainmentUpdateQuickReaction: Self { .init("entertainment.updateQuickReaction") }
}

public enum EntertainmentAppActions {
    public static func shareLinkObserved(_ context: any AccountContextProtocol, _ link: String, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.entertainmentShareLink, context, (link, origin))
    }

    public static func makeStickerImageObserved(_ context: any AccountContextProtocol, _ window: Window, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?, doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
        AppActions.perform(.entertainmentMakeStickerImage, context, (window, analyticsContext, journey, doneMenu, completion))
    }

    public static func openStickersBotObserved(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.entertainmentOpenStickersBot, context, origin)
    }
}

public protocol EntertainmentStickerPremiumPreview: AnyObject {
    func rawRecord(file: TelegramMediaFile, width: CGFloat, dark: Bool) -> Value
    func reset()
    func hostedLayer(for element: Element) -> LoomHostedLayer?
}

public struct EntertainmentUIHooks {
    public let makePreviewSender: (TelegramMediaFile, any ChatInteractionProtocol) -> ModalViewController?
    public let makeTopicIconFile: (String, Int32, Bool) -> TelegramMediaFile
    public let previewViewType: (EntertainmentPreviewKind) -> ModalPreviewControllerView.Type
    public let launchSendFlight: (any ChatInteractionProtocol, NSView, NSRect, CALayer?, MediaId) -> Void
    public var appendPackEmojiWithContext: ((any ChatInteractionProtocol, NSAttributedString, AnalyticsContext) -> Void)?
    public func appendPackEmojiObserved(_ interaction: any ChatInteractionProtocol, text: NSAttributedString, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: interaction.interactionContext.engine, peerId: interaction.peerId, inherited: analyticsContext)
        if let peer = interaction.peer { origin = origin.restricting(peerId: peer.id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let appendPackEmojiWithContext {
            appendPackEmojiWithContext(interaction, text, origin)
        } else {
            _ = interaction.appendText(chatInputTextExcludingAnalytics(text), selectedRange: nil)
        }
    }

    public var sendPackStickerWithContext: ((any ChatInteractionProtocol, TelegramMediaFile, Bool, Bool, AnalyticsContext) -> Void)?
    public func sendPackStickerObserved(_ interaction: any ChatInteractionProtocol, file: TelegramMediaFile, silent: Bool, scheduled: Bool, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: interaction.interactionContext.engine, peerId: interaction.peerId, inherited: analyticsContext)
        if let peer = interaction.peer { origin = origin.restricting(peerId: peer.id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendPackStickerWithContext {
            sendPackStickerWithContext(interaction, file, silent, scheduled, origin)
        } else {
            interaction.sendFile(file, silent: silent, query: nil, scheduled: scheduled, collectionId: nil)
        }
    }

    public var sendCreatedStickerWithAnalytics: ((any ChatInteractionProtocol, TelegramMediaFile, AnalyticsContext, AnalyticsStickerSendRequest?) -> Void)?
    public var emojiPanelCategories: () -> [[String]] = { [] }
    public var makeStickerPremiumPreview: (Account) -> (any EntertainmentStickerPremiumPreview)? = { _ in nil }
    public var makeStarsEffectLayer: (NSColor, CGSize, CGRect) -> CALayer? = { _, _, _ in nil }

    public func sendCreatedStickerObserved(_ interaction: any ChatInteractionProtocol, file: TelegramMediaFile, analyticsContext: AnalyticsContext, request: AnalyticsStickerSendRequest?) {
        if let sendCreatedStickerWithAnalytics {
            sendCreatedStickerWithAnalytics(interaction, file, analyticsContext, request)
        } else {
            request?.end()
            let presentation = analyticsContext.beginPresentation()
            withExtendedLifetime(presentation) {
                interaction.sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil)
            }
        }
    }

    public init(makePreviewSender: @escaping (TelegramMediaFile, any ChatInteractionProtocol) -> ModalViewController?,
                makeTopicIconFile: @escaping (String, Int32, Bool) -> TelegramMediaFile,
                previewViewType: @escaping (EntertainmentPreviewKind) -> ModalPreviewControllerView.Type,
                launchSendFlight: @escaping (any ChatInteractionProtocol, NSView, NSRect, CALayer?, MediaId) -> Void = { _, _, _, _, _ in }) {
        self.makePreviewSender = makePreviewSender
        self.makeTopicIconFile = makeTopicIconFile
        self.previewViewType = previewViewType
        self.launchSendFlight = launchSendFlight
    }

    private static var _shared: EntertainmentUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: EntertainmentUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("EntertainmentUIHooks.install must be called before the entertainment panel is used")
        fatalError("EntertainmentUIHooks.install must be called before the entertainment panel is used")
    }

    public static func install(_ hooks: EntertainmentUIHooks) {
        assert(Thread.isMainThread, "EntertainmentUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}
