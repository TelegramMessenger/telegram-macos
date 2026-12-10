import BasicAlerts
import AppAnalytics
import ChatHistoryModel
import Cocoa
import InputDataUI
import InputView
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMediaImages
import StickerPreview
import MediaSenderTypes
import LottiePlayer
import TelegramTheme
import TelegramUtils

public struct PreviewSenderPaintRequest {
    public let context: any AccountContextProtocol
    public let url: URL
    public let existingData: OpaqueEditedImageData?
    public let image: CGImage
    public let analyticsContext: AnalyticsContext
    public let onCancelled: () -> Void
    public let beginExport: () -> Bool
    public let setDisposable: (Disposable?) -> Void
    public let startRendering: (@escaping () -> Void) -> Void
    public let updatePreview: (CGImage?) -> Void
    public let finishRendering: (Bool) -> Void
    public let applyResult: (URL, OpaqueEditedImageData?) -> Bool
    public let retryEditing: () -> Bool

    public init(
        context: any AccountContextProtocol,
        url: URL,
        existingData: OpaqueEditedImageData?,
        image: CGImage,
        analyticsContext: AnalyticsContext,
        onCancelled: @escaping () -> Void,
        beginExport: @escaping () -> Bool,
        setDisposable: @escaping (Disposable?) -> Void,
        startRendering: @escaping (@escaping () -> Void) -> Void,
        updatePreview: @escaping (CGImage?) -> Void,
        finishRendering: @escaping (Bool) -> Void,
        applyResult: @escaping (URL, OpaqueEditedImageData?) -> Bool,
        retryEditing: @escaping () -> Bool
    ) {
        self.context = context
        self.url = url
        self.existingData = existingData
        self.image = image
        self.analyticsContext = analyticsContext
        self.onCancelled = onCancelled
        self.beginExport = beginExport
        self.setDisposable = setDisposable
        self.startRendering = startRendering
        self.updatePreview = updatePreview
        self.finishRendering = finishRendering
        self.applyResult = applyResult
        self.retryEditing = retryEditing
    }
}

public struct PreviewSenderImageEditorHooks {
    public var videoEditIcon: () -> NSImage? = { nil }
    public var originalUrl: (OpaqueEditedImageData) -> URL? = { _ in nil }
    public var makePaintCanvasModal: (PreviewSenderPaintRequest) -> ModalViewController? = { _ in nil }

    public init() {}

    private static var _shared: PreviewSenderImageEditorHooks?

    public static var shared: PreviewSenderImageEditorHooks {
        _shared ?? PreviewSenderImageEditorHooks()
    }

    public static func install(_ hooks: PreviewSenderImageEditorHooks) {
        assert(Thread.isMainThread, "PreviewSenderImageEditorHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public struct PreviewSenderEmojiSelectedItem : Equatable {
    public enum Selection : Equatable {
        case normal
        case transparent
    }
    public enum Source : Equatable {
        case builtin(String)
        case custom(Int64)
    }
    public let source : Source
    public let type: Selection
    public init(source: Source, type: Selection) {
        self.source = source
        self.type = type
    }
}

public struct PreviewSenderEmojies {
    public let controller: ViewController
    public let update: (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, AnyObject) -> Void

    public init(controller: ViewController, update: @escaping (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, AnyObject) -> Void) {
        self.controller = controller
        self.update = update
    }
}

public struct PreviewSenderSchedule {
    public let date: Date
    public let repeatPeriod: Int32?

    public init(date: Date, repeatPeriod: Int32? = nil) {
        self.date = date
        self.repeatPeriod = repeatPeriod
    }
}

public struct PreviewSenderDeferredSendAction {
    public let isAvailable: () -> Bool
    public let takeIfCurrent: () -> Bool

    public init(isAvailable: @escaping () -> Bool, takeIfCurrent: @escaping () -> Bool) {
        self.isAvailable = isAvailable
        self.takeIfCurrent = takeIfCurrent
    }
}

public enum PreviewSenderSendMode {
    case scheduled
    case normal
    case disabled
}

public protocol PreviewSenderAgentGlowHost: AnyObject {
    func show()
    func finish()
}

public protocol PreviewSenderDocumentPasteCoordinator: AnyObject {
    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any PreviewSenderChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void)
    func dispose()
}

public protocol PreviewSenderMediaParametersHost: AnyObject {
    func makeLabelsForWidth(_ width: CGFloat)
}

public protocol PreviewSenderMediaContentViewHost: AnyObject {
    var view: NSView { get }
    var contentIdentifier: String { get }
    func update(with media: Media, size: NSSize, context: any AccountContextProtocol, parameters: (any PreviewSenderMediaParametersHost)?, animated: Bool, positionFlags: LayoutPositionFlags?)
    func previewMediaIfPossible() -> Bool
    func interactionContentView(for innerId: AnyHashable, animateIn: Bool) -> NSView
    func willRemove()
    func shake()
    func quickPreviewMedia(includeExtendedTypes: Bool) -> (QuickPreviewMedia, NSView?)?
    func setBackgroundColor(_ color: NSColor)
    func setNeedsDisplay(_ value: Bool)
}

public protocol PreviewSenderGroupedLayoutHost: AnyObject {
    var count: Int { get }
    var messages: [Message] { get }
    var dimensions: NSSize { get }
    func measure(_ size: NSSize, preview: Bool)
    func frame(at index: Int) -> NSRect
    func moveItemIfNeeded(at index: Int, point: NSPoint) -> Int?
}

public protocol PreviewSenderChatSession: AnyObject {
    var context: any AccountContextProtocol { get }
    var contextUnderlyingObject: AnyObject { get }
    var peer: Peer? { get }
    var peerId: PeerId { get }
    var isSecretChat: Bool { get }
    var isThreadMode: Bool { get }
    var isHistoryOrThreadMode: Bool { get }
    var hasCustomChatContents: Bool { get }
    var canScheduleInMenu: Bool { get }
    var sendMode: PreviewSenderSendMode { get }
    var cachedData: CachedPeerData? { get }
    var threadInfo: MessageHistoryThreadData? { get }
    var slowMode: SlowMode? { get }
    var sendPaidMessageStars: StarsAmount? { get }
    var starsState: StarsContext.State? { get }
    var alwaysPaidMessage: Bool { get }
    var totalBoostNeed: Int32? { get }
    var canScheduleWhenOnline: Bool { get }
    var isNormalState: Bool { get }
    var inputState: ChatTextInputState { get }
    var effectiveInput: ChatTextInputState { get }
    var chatMessageEffect: ChatInterfaceMessageEffect? { get }
    var contextMessageEffect: ChatInterfaceMessageEffect? { get }
    var contextMessageEffectValue: AvailableMessageEffects.MessageEffect? { get }
    var contextEffectiveInput: ChatTextInputState { get }
    var hasContextQueryResult: Bool { get }

    func setInheritedAnalyticsContext(_ analyticsContext: AnalyticsContext)
    func captureAnalyticsContext(inherited: AnalyticsContext?) -> AnalyticsContext
    func captureDeferredSendAction() -> PreviewSenderDeferredSendAction
    func clearChatInputAndEffect()
    func restoreChatInputAndEffect(_ input: ChatTextInputState?)
    func setChatEffectiveInput(_ input: ChatTextInputState)
    func setAlwaysPaidMessage(_ value: Bool)
    func setContextMessageEffect(_ effect: ChatInterfaceMessageEffect?)
    func removeContextMessageEffectRect()
    func setContextEffectiveInput(_ input: ChatTextInputState)
    func appendContextAttributedText(_ text: NSAttributedString)
    func replaceContextMention(peer: Peer, in textInputState: ChatTextInputState)
    func setContextMovePeerToInput(_ handler: @escaping (Peer) -> Void)
    func observeContextUpdates(_ handler: @escaping (ChatTextInputState, ChatTextInputState, Bool, Bool) -> Void) -> Disposable
    func observeChatRestrictions(_ handler: @escaping (Bool, Bool, Bool) -> Void) -> Disposable
    func updateContextQuery(state: ChatTextInputState, hostView: @escaping () -> NSView?, anchorView: @escaping (NSView) -> NSView)
    func disposeContextQuery()
    func launchMediaSendFlight(view: NSView, rect: NSRect)
    func sendAppFile(_ file: TelegramMediaFile, silent: Bool, caption: ChatTextInputState?, atDate: PreviewSenderSchedule?)
    func sendMessageObserved(silent: Bool, atDate: PreviewSenderSchedule?, effect: AvailableMessageEffects.MessageEffect?, submission: AnalyticsMediaSubmission?, part: Int)
    func sendMediasObserved(_ medias: [Media], input: ChatTextInputState, isCollage: Bool, additionalMessage: ChatTextInputState?, silent: Bool, atDate: PreviewSenderSchedule?, isSpoiler: Bool, spoilerIndices: Set<Int>, effect: AvailableMessageEffects.MessageEffect?, leadingText: Bool, submission: AnalyticsMediaSubmission?, part: Int)
    func isPaidMessagePriceCurrent(_ price: StarsAmount) -> Bool
    func boostToUnrestrict(totalBoostNeed: Int32)
}

private final class PlaceholderPreviewSenderDocumentPasteCoordinator: PreviewSenderDocumentPasteCoordinator {
    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any PreviewSenderChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void) {}
    func dispose() {}
}

public struct PreviewSenderChatHooks {
    public var makeChatSession: (AnyObject) -> (any PreviewSenderChatSession)? = { _ in nil }
    public var makeMediaContentView: (Media) -> (any PreviewSenderMediaContentViewHost)? = { _ in nil }
    public var makeInteractiveContentView: () -> (any PreviewSenderMediaContentViewHost)? = { nil }
    public var mediaContentIdentifier: (Media) -> String = { _ in "" }
    public var mediaContentSize: (Media, CGFloat) -> NSSize = { _, width in NSMakeSize(width, width) }
    public var makeMediaParameters: (Media, any AccountContextProtocol, TelegramPresentationTheme, Bool, Int64?) -> (any PreviewSenderMediaParametersHost)? = { _, _, _, _, _ in nil }
    public var makeGroupMediaParameters: (Media, Bool) -> (any PreviewSenderMediaParametersHost)? = { _, _ in nil }
    public var makeGroupedLayout: ([Message]) -> (any PreviewSenderGroupedLayoutHost)? = { _ in nil }
    public var isMediaContentView: (NSView) -> Bool = { _ in false }
    public var makeMessageEffectView: (Account, TelegramMediaFile, NSSize) -> NSView? = { _, _, _ in nil }
    public var makeMessageEffectsPanel: (any AccountContextProtocol, PeerId, [AvailableMessageEffects.MessageEffect], [PreviewSenderEmojiSelectedItem], ChatInterfaceMessageEffect?, TelegramPresentationTheme, String, @escaping () -> Void, @escaping (Int64, NSRect?) -> Void) -> Window? = { _, _, _, _, _, _, _, _, _ in nil }
    public var makeDocumentPasteCoordinator: () -> any PreviewSenderDocumentPasteCoordinator = { PlaceholderPreviewSenderDocumentPasteCoordinator() }
    public var canProcessPasteboard: (NSPasteboard, any AccountContextProtocol) -> Bool = { _, _ in false }
    public var pasteboardAttributedText: (NSPasteboard) -> Signal<NSAttributedString, NoError>? = { _ in nil }
    public var pasteboardUrls: (NSPasteboard, any AccountContextProtocol) -> Signal<[URL], NoError> = { _, _ in .single([]) }
    public var swapEmojiQueryRange: (ChatTextInputState) -> Range<String.Index>? = { _ in nil }
    public var verifyChatSendPayment: (Window, String, String, String, String?, AnalyticsContext, @escaping (ConfirmResult) -> Void, @escaping () -> Void, @escaping () -> Void) -> Void = { _, _, _, _, _, _, _, _, dismissed in dismissed() }
    public var transformAgentCaption: (PeerId, ChatTextInputState) -> (marked: String, signal: Signal<String, NoError>)? = { _, _ in nil }
    public var decodeAgentCaption: (String, ChatTextInputState) -> ChatTextInputState? = { _, _ in nil }
    public var makeAgentGlow: (CALayer, CGRect, CGFloat) -> (any PreviewSenderAgentGlowHost)? = { _, _, _ in nil }
    public var archiveResourceReady: (LocalFileArchiveMediaResource) -> Signal<Bool, NoError> = { _ in .single(false) }
    public var removeArchiveResource: (LocalFileArchiveMediaResource) -> Void = { _ in }

    public init() {}

    private static var _shared: PreviewSenderChatHooks?

    public static var shared: PreviewSenderChatHooks {
        _shared ?? PreviewSenderChatHooks()
    }

    public static func install(_ hooks: PreviewSenderChatHooks) {
        assert(Thread.isMainThread, "PreviewSenderChatHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public extension AppAction where Input == TelegramPresentationTheme, Output == PreviewSenderEmojies? {
    static var previewSenderMakeEmojies: Self { .init("previewSender.makeEmojies") }
}

public extension AppAction where Input == (PeerId, [PreviewSenderEmojiSelectedItem], (StickerPackItem, NSRect?) -> Void, NSView & StickerFramesCollector), Output == Void {
    static var previewSenderShowMessageEffectsWindow: Self { .init("previewSender.showMessageEffectsWindow") }
}

public extension AppAction where Input == (URL, SelectionRectDimensions?, AnalyticsContext?, (URL, OpaqueEditedImageData?) -> Void, () -> Void, () -> Void, (ModalViewController?) -> Void), Output == Void {
    static var previewSenderLoadEditImageModal: Self { .init("previewSender.loadEditImageModal") }
}

public extension AppAction where Input == (URL, OpaqueEditedImageData?, Bool, Bool, CGImage, AnalyticsContext?, (URL, OpaqueEditedImageData?) -> Void, () -> Void, () -> Void), Output == ModalViewController? {
    static var previewSenderMakeEditImageModal: Self { .init("previewSender.makeEditImageModal") }
}

public extension AppAction where Input == (URL, Any?, Bool, AnalyticsContext, () -> Void, (URL, Any?) -> Void), Output == ModalViewController? {
    static var previewSenderMakeVideoEditorModal: Self { .init("previewSender.makeVideoEditorModal") }
}

public extension AppAction where Input == Void, Output == Signal<[AvailableMessageEffects.MessageEffect], NoError> {
    static var previewSenderAvailableMessageEffects: Self { .init("previewSender.availableMessageEffects") }
}

public enum PreviewSenderLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("media.paidprice", bundle: .module) { context, arguments in
            let cancelled = arguments.native("cancelled", as: (() -> Void).self)
            return MediaPaidPriceLoomLibrary.make(context: context, cancelled: cancelled)
        }
    }
}
