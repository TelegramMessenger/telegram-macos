import InputDataUI
import InputView
import LoomCore
import LoomUI
import Cocoa
import CoreLocation
import MapKit
import ModalAlerts
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MediaSenderTypes
import TelegramTheme
import TelegramUtils
import ColorPalette
import ThemeSettings
import ChatModeTypes

public protocol StoryMediaParentView: AnyObject {
    var mainTable: PageScrollable? { get }
}

public protocol StoryMediaParentController: AnyObject {
    associatedtype ParentView: StoryMediaParentView
    var genericView: ParentView { get }
    var currentMainPage: ((PageScrollable?, Bool, Bool)->Void)? { get }
    func changeState()
}

public protocol StoryCanvasEdits {
    var hasAnimation: Bool { get }
    var mediaAreas: [MediaArea] { get }
    func forPosting() -> any StoryCanvasEdits
    func archive() throws -> Data
    func renderPhoto(_ image: CGImage) -> CGImage
    func videoOverlay(size: CGSize) -> ((Double) -> CGImage?)?
    func animatedPhotoFrames(_ image: CGImage) -> ((Double) -> CGImage?)?
    func renderAnimatedPhoto(_ image: CGImage) -> Signal<URL?, NoError>
}

public struct StoryCameraInsetTransform {
    public let id: Int64
    public var center: CGPoint
    public var widthFraction: CGFloat
    public var rotation: CGFloat

    public init(id: Int64, center: CGPoint, widthFraction: CGFloat, rotation: CGFloat) {
        self.id = id
        self.center = center
        self.widthFraction = widthFraction
        self.rotation = rotation
    }
}

public protocol StoryCameraInsetEdits: StoryCanvasEdits {
    func cameraInset(at point: CGPoint) -> StoryCameraInsetTransform?
    func placingCameraInset(_ transform: StoryCameraInsetTransform) -> any StoryCanvasEdits
}

public enum StoryCreationTool {
    case draw
    case text
    case stickers
    case link
    case preview(CGPoint)
}

public struct StoryCanvasSetup {
    public let tool: StoryCreationTool
    public let sourceLocation: CLLocationCoordinate2D?
    public let legacyLink: StoryCreationLink?
    public let previewFrame: (CGSize) -> CGRect
}

public protocol StoryEntertainmentHost: AnyObject {
    var entertainmentController: ViewController { get }
    var emojiController: ViewController? { get }
    func update(chatInteraction: AnyObject)
    func updateEmojiPanel(chatInteraction: AnyObject)
}

public protocol StoryEmojiPopoverHost: AnyObject {
    func show(for anchor: Control, insert: @escaping (NSAttributedString) -> Void)
}

public enum StorySelectedReaction: Equatable {
    case builtin(String)
    case custom(Int64)
}

public enum StoryFileExtensionGroup {
    case photo
    case video
    case audio
    case media
}

public enum StoryRecordingStatus: Equatable {
    case paused(duration: Double)
    case recording(duration: Double)
}

public protocol StoryRecordingSession: AnyObject {
    var isAudio: Bool { get }
    var autohold: Bool { get }
    var analyticsContext: AnalyticsContext? { get }
    var analyticsRecordingJourney: AnalyticsRecordingJourney? { get }
    var contextBoundData: Signal<[MediaSenderContainer], NoError> { get }
    var micLevel: Signal<Float, NoError> { get }
    var status: Signal<StoryRecordingStatus, NoError> { get }
    var holdUpdates: Signal<Bool, NoError> { get }
    func setHold(_ value: Bool)
    func stop()
    func dispose()
}

public struct StoryStarSliderMapper {
    public let initialRealValue: Int
    public let initialSliderValue: Int
    public let minValue: Int
    public let sliderValueForReal: (Int) -> Int
    public let clampedSliderValue: (Int) -> Int
    public let realValueForSlider: (Int) -> Int

    public init(
        initialRealValue: Int,
        initialSliderValue: Int,
        minValue: Int,
        sliderValueForReal: @escaping (Int) -> Int,
        clampedSliderValue: @escaping (Int) -> Int,
        realValueForSlider: @escaping (Int) -> Int
    ) {
        self.initialRealValue = initialRealValue
        self.initialSliderValue = initialSliderValue
        self.minValue = minValue
        self.sliderValueForReal = sliderValueForReal
        self.clampedSliderValue = clampedSliderValue
        self.realValueForSlider = realValueForSlider
    }
}

public enum StoryAttachMediaType {
    case photo
    case video
}

public struct StoryDeferredSendAction {
    public let isAvailable: () -> Bool
    public let takeIfCurrent: () -> Bool

    public init(isAvailable: @escaping () -> Bool, takeIfCurrent: @escaping () -> Bool) {
        self.isAvailable = isAvailable
        self.takeIfCurrent = takeIfCurrent
    }
}

public struct StoryMessageEntitiesOptions {
    public let fontSize: CGFloat
    public let textColor: NSColor
    public let linkColor: NSColor
    public let monospacedPre: NSColor?
    public let monospacedCode: NSColor?
    public let underlineLinks: Bool
    public let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void
    public let hashtag: ((String) -> Void)?

    public init(
        fontSize: CGFloat,
        textColor: NSColor,
        linkColor: NSColor,
        monospacedPre: NSColor? = nil,
        monospacedCode: NSColor? = nil,
        underlineLinks: Bool = false,
        openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in },
        hashtag: ((String) -> Void)? = nil
    ) {
        self.fontSize = fontSize
        self.textColor = textColor
        self.linkColor = linkColor
        self.monospacedPre = monospacedPre
        self.monospacedCode = monospacedCode
        self.underlineLinks = underlineLinks
        self.openInfo = openInfo
        self.hashtag = hashtag
    }
}

public protocol StoryDocumentPasteCoordinator: AnyObject {
    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any StoryChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void)
    func dispose()
}

public protocol StoryCaptionSuggestionsHost: AnyObject {
    func updateLayoutIfVisible(animated: Bool)
    func showMentions(_ peers: [Peer], in view: NSView, relativeView: NSView, animated: Bool)
    func dismiss(in view: NSView?, relativeView: NSView)
}

public protocol StorySendAsViewHost: AnyObject {
    var view: NSView { get }
    func update(peers: [SendAsPeer], currentPeerId: PeerId, chatSession: any StoryChatSession, animated: Bool, photoSize: CGFloat)
}

public protocol StoryReactionsListHost: AnyObject {
    var view: NSView { get }
    func invokeFirst()
}

public protocol StoryChatSession: AnyObject {
    var underlyingObject: AnyObject { get }
    var interactionContext: any AccountContextProtocol { get }
    var peer: Peer? { get }
    var peerId: PeerId { get }
    var sendPaidMessageStars: StarsAmount? { get }
    var starsState: StarsContext.State? { get }
    var alwaysPaidMessage: Bool { get }

    var onToggleSendAs: ((PeerId) -> Void)? { get set }
    var onSendAppFile: ((TelegramMediaFile, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void)? { get set }
    var onSendPlainText: ((String) -> Void)? { get set }
    var onAppendAttributedText: ((NSAttributedString) -> Void)? { get set }
    var onPresentPreviewSenderWithJourney: (([URL], Bool, NSAttributedString?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)? { get set }
    var onSendMediasWithAnalytics: (([Media], ChatTextInputState, Bool, ChatTextInputState?, Bool, Date?, Bool, AvailableMessageEffects.MessageEffect?, Bool, AnalyticsMediaSubmission?, Int, Set<Int>) -> Void)? { get set }
    var onSendMediaWithJourney: (([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?) -> Void)? { get set }
    var onSendRecordingMediaWithAnalytics: (([MediaSenderContainer], AnalyticsContext?, AnalyticsRecordingRequest?) -> Void)? { get set }
    var onAttachFile: (() -> Void)? { get set }
    var onAttachPhotoOrVideo: ((StoryAttachMediaType?) -> Void)? { get set }
    var onInputContextDidScroll: (() -> Void)? { get set }
    var onInputStateChanged: ((ChatTextInputState, Bool, SlowMode?, Bool, Bool) -> Void)? { get set }

    func startObservingInput() -> Disposable
    func setAlwaysPaidMessage(_ value: Bool)
    func setStarsState(_ state: StarsContext.State?)
    func updateStoryPeer(_ peer: Peer?, paidMessage: StarsAmount?, alwaysPaidMessage: Bool, slowModeTimeout: Int32?, slowModeValidUntil: Int32?, timestamp: Int32)
    func updateEffectiveInputState(_ state: ChatTextInputState)
    func setSelectionState(active: Bool)
    func appendText(_ attributed: NSAttributedString)
    func clean()
    func invalidateDocumentPastes()
    func captureDeferredSendAction() -> StoryDeferredSendAction
    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext
    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney?
    func showPreviewSender(_ urls: [URL], asMedia: Bool, attributedString: NSAttributedString?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?)
    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?)
    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?)
    func attachFile()
    func attachPhotoOrVideo(_ type: StoryAttachMediaType?)
    func processPasteboard(_ pasteboard: NSPasteboard, window: Window) -> Bool
    func updateInputContext(in container: NSView, relativeView: NSView, animated: Bool, updatedSize: @escaping (NSSize, Bool) -> Void, onDisappear: @escaping () -> Void)
}

private final class PlaceholderStoryDocumentPasteCoordinator: StoryDocumentPasteCoordinator {
    func paste(_ signal: Signal<NSAttributedString, NoError>, chatSession: any StoryChatSession, completion: @escaping (NSAttributedString, (NSAttributedString) -> Void) -> Void) {}
    func dispose() {}
}

private final class PlaceholderStoryChatSession: StoryChatSession {
    let interactionContext: any AccountContextProtocol
    var underlyingObject: AnyObject { self }
    var peer: Peer? { nil }
    var peerId: PeerId { PeerId(0) }
    var sendPaidMessageStars: StarsAmount? { nil }
    var starsState: StarsContext.State? { nil }
    var alwaysPaidMessage: Bool { false }

    var onToggleSendAs: ((PeerId) -> Void)?
    var onSendAppFile: ((TelegramMediaFile, AnalyticsContext?, AnalyticsStickerSendRequest?) -> Void)?
    var onSendPlainText: ((String) -> Void)?
    var onAppendAttributedText: ((NSAttributedString) -> Void)?
    var onPresentPreviewSenderWithJourney: (([URL], Bool, NSAttributedString?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)?
    var onSendMediasWithAnalytics: (([Media], ChatTextInputState, Bool, ChatTextInputState?, Bool, Date?, Bool, AvailableMessageEffects.MessageEffect?, Bool, AnalyticsMediaSubmission?, Int, Set<Int>) -> Void)?
    var onSendMediaWithJourney: (([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?) -> Void)?
    var onSendRecordingMediaWithAnalytics: (([MediaSenderContainer], AnalyticsContext?, AnalyticsRecordingRequest?) -> Void)?
    var onAttachFile: (() -> Void)?
    var onAttachPhotoOrVideo: ((StoryAttachMediaType?) -> Void)?
    var onInputContextDidScroll: (() -> Void)?
    var onInputStateChanged: ((ChatTextInputState, Bool, SlowMode?, Bool, Bool) -> Void)?

    init(context: any AccountContextProtocol) {
        self.interactionContext = context
    }

    func startObservingInput() -> Disposable { EmptyDisposable }
    func setAlwaysPaidMessage(_ value: Bool) {}
    func setStarsState(_ state: StarsContext.State?) {}
    func updateStoryPeer(_ peer: Peer?, paidMessage: StarsAmount?, alwaysPaidMessage: Bool, slowModeTimeout: Int32?, slowModeValidUntil: Int32?, timestamp: Int32) {}
    func updateEffectiveInputState(_ state: ChatTextInputState) {}
    func setSelectionState(active: Bool) {}
    func appendText(_ attributed: NSAttributedString) {}
    func clean() {}
    func invalidateDocumentPastes() {}
    func captureDeferredSendAction() -> StoryDeferredSendAction {
        StoryDeferredSendAction(isAvailable: { false }, takeIfCurrent: { false })
    }
    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext {
        inherited ?? Analytics.shared.unresolvedContext()
    }
    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney? { nil }
    func showPreviewSender(_ urls: [URL], asMedia: Bool, attributedString: NSAttributedString?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
        journey?.discard()
    }
    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?) {}
    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?) {
        request?.end()
    }
    func attachFile() {}
    func attachPhotoOrVideo(_ type: StoryAttachMediaType?) {}
    func processPasteboard(_ pasteboard: NSPasteboard, window: Window) -> Bool { false }
    func updateInputContext(in container: NSView, relativeView: NSView, animated: Bool, updatedSize: @escaping (NSSize, Bool) -> Void, onDisappear: @escaping () -> Void) {}
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation), Output == Void {
    static var storiesNavigateToChat: Self { .init("stories.navigateToChat") }
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var storiesPushPeerInfo: Self { .init("stories.pushPeerInfo") }
}

public extension AppAction where Input == Void, Output == Void {
    static var storiesPushMyStories: Self { .init("stories.pushMyStories") }
}

public extension AppAction where Input == (StoryListContext, PeerId, StoryInitialIndex?, AnalyticsContext?), Output == Void {
    static var storiesShowListStory: Self { .init("stories.showListStory") }
}

public extension AppAction where Input == (CGImage, StoryCanvasSetup, (any StoryCanvasEdits)?, ((any StoryCanvasEdits)?) -> Void, () -> Void), Output == ViewController? {
    static var storiesMakeStoryCanvas: Self { .init("stories.makeStoryCanvas") }
}

public extension AppAction where Input == (Window, URL, (URL?) -> Void), Output == Void {
    static var storiesCropStoryPhoto: Self { .init("stories.cropStoryPhoto") }
}

public extension AppAction where Input == (String, Window), Output == Void {
    static var storiesShowShareLink: Self { .init("stories.showShareLink") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var storiesPushPeerInfoIfNeeded: Self { .init("stories.pushPeerInfoIfNeeded") }
}

public extension AppAction where Input == (TelegramMediaStory, Bool, StoryId, () -> Void, TelegramPresentationTheme), Output == Void {
    static var storiesShowShareStory: Self { .init("stories.showShareStory") }
}

public extension AppAction where Input == (NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Any {
    static var storiesMakeInAppLink: Self { .init("stories.makeInAppLink") }
}

public extension AppAction where Input == Void, Output == BlockedPeersContext {
    static var storiesBlockedPeersContext: Self { .init("stories.blockedPeersContext") }
}

public enum StoriesAppActions {
    public static func showListStoryObserved(_ context: any AccountContextProtocol, _ listContext: StoryListContext, _ peerId: PeerId, _ initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        if let initialId { origin = origin.restricting(peerId: initialId.peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.storiesShowListStory, context, (listContext, peerId, initialId, origin))
    }
}

public struct StoriesHooks {
    public let generateLiveStreamBadge: (CGFloat, NSColor?) -> CGImage
    public var restoreStoryCanvas: ((Data) throws -> any StoryCanvasEdits)?
    public var makeStoryCameraInset: ((CGImage, CGRect, CGSize) -> (any StoryCanvasEdits)?)?
    public var loomEnvironment: ((TelegramPresentationTheme) -> LoomUIEnvironment)?
    public var reverseGeocodeCityStreet: ((Double, Double) -> Signal<(city: String?, street: String?), NoError>)?
    public var configureLocationPinMap: ((MKMapView, CLLocationCoordinate2D) -> Void)?
    public var dequeueLocationPinView: ((MKMapView, MKAnnotation) -> MKAnnotationView?)?
    public var fixUndefinedEmojies: (NSMutableAttributedString) -> Void = { _ in }
    public var selectStoryPrivacyPeers: (Window, any AccountContextProtocol, String, TelegramPresentationTheme, Set<PeerId>) -> Signal<[PeerId], NoError> = { _, _, _, _, _ in .complete() }
    public var makeStoryEntertainment: (any AccountContextProtocol, NSSize, TelegramPresentationTheme, AnalyticsContext) -> (any StoryEntertainmentHost)? = { _, _, _, _ in nil }
    public var makeStoryEmojiPopover: (any AccountContextProtocol, TelegramPresentationTheme) -> (any StoryEmojiPopoverHost)? = { _, _ in nil }
    public var showStoryReactionsWindow: (any AccountContextProtocol, PeerId, [StorySelectedReaction], NSView, TelegramPresentationTheme, String, @escaping (TelegramMediaFile, NSRect?) -> Void, @escaping () -> Void) -> Void = { _, _, _, _, _, _, _, _ in }
    public var premiumStatusControlSize: (Peer, Bool, Bool) -> NSSize? = { _, _, _ in nil }
    public var makePremiumStatusLayer: (Peer, any AccountContextProtocol, Bool, Bool) -> (layer: CALayer, setVisibilityView: (NSView?) -> Void)? = { _, _, _, _ in nil }
    public var animatedEmojies: (any AccountContextProtocol, [String]) -> Signal<[String: StickerPackItem], NoError> = { _, _ in .single([:]) }
    public var emojiesReactions: (any AccountContextProtocol, Int) -> Signal<ItemCollectionsView, NoError> = { _, _ in .complete() }
    public var fileExtensions: (StoryFileExtensionGroup) -> [String] = { _ in [] }
    public var openFilePanel: ([String]?, Bool, Bool, NSWindow, NSAppearance?, AnalyticsContext?, (() -> Void)?, @escaping ([String]?) -> Void) -> Void = { _, _, _, _, _, _, _, completion in
        completion(nil)
    }
    public var showSavedPathSuccess: (String) -> Void = { _ in }
    public var startStoryRecording: (any AccountContextProtocol, AnalyticsContext, AnalyticsRecordingJourney, Bool, Bool, @escaping ([MediaSenderContainer]) -> Void, (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?, @escaping () -> Void) -> (any StoryRecordingSession)? = { _, _, _, _, _, _, _, _ in nil }
    public var closeStoryVideoRecorder: () -> Void = {}
    public var starReactionLiveLayers: LoomHostedLayerFactory = { _ in nil }
    public var makeStarSliderMapper: (Int, Int, Int, Bool, Int) -> StoryStarSliderMapper = { realValue, _, _, _, minValue in
        let clamped = max(realValue, minValue)
        return StoryStarSliderMapper(
            initialRealValue: clamped,
            initialSliderValue: clamped,
            minValue: minValue,
            sliderValueForReal: { max($0, minValue) },
            clampedSliderValue: { max($0, minValue) },
            realValueForSlider: { max($0, minValue) }
        )
    }
    public var makeStarAmountBadgeLayout: (LoomHostText) -> (String) -> Value = { _ in { _ in .null } }
    public var showStarsTopupPurchase: (any AccountContextProtocol, EnginePeer, Int64, Window) -> Void = { _, _, _, _ in }
    public var makeLiveStreamStarReactionsController: (any AccountContextProtocol, EnginePeer, [GroupCallMessagesContext.TopStarsItem], @escaping (Int) -> Void, TelegramPresentationTheme) -> ModalViewController? = { _, _, _, _, _ in nil }
    public var makeStoryChatSession: (any AccountContextProtocol, AnalyticsContext) -> any StoryChatSession = { context, _ in PlaceholderStoryChatSession(context: context) }
    public var makeStoryCaptionSuggestions: (any AccountContextProtocol, @escaping () -> CGFloat, @escaping (Peer) -> Void) -> (any StoryCaptionSuggestionsHost)? = { _, _, _ in nil }
    public var makeStorySendAsView: () -> (any StorySendAsViewHost)? = { nil }
    public var makeStoryDocumentPasteCoordinator: () -> any StoryDocumentPasteCoordinator = { PlaceholderStoryDocumentPasteCoordinator() }
    public var pasteboardAttributedText: (NSPasteboard) -> Signal<NSAttributedString, NoError>? = { _ in nil }
    public var makeStoryReactionsList: (any AccountContextProtocol, [ContextReaction], Int, Bool, TelegramPresentationTheme, @escaping (MessageReaction.Reaction, CGRect?) -> Void, ((NSView) -> Void)?) -> (Window, any StoryReactionsListHost)? = { _, _, _, _, _, _, _ in nil }
    public var makeSeenPeerMenuItem: (String, Peer, any AccountContextProtocol, @escaping () -> Void) -> ContextMenuItem = { title, _, _, handler in ContextMenuItem(title, handler: handler) }
    public var transformStoryCaption: (PeerId, String) -> Signal<String, NoError>? = { _, _ in nil }
    public var swapEmojiQueryRange: (ChatTextInputState) -> Range<String.Index>? = { _ in nil }
    public var openStoryChat: (any AccountContextProtocol, PeerId, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in }
    public var verifyChatSendPayment: (Window, String, String, String, String?, AnalyticsContext, @escaping (ConfirmResult) -> Void, @escaping () -> Void, @escaping () -> Void) -> Void = { _, _, _, _, _, _, _, _, dismissed in dismissed() }
    public var bindPreviewSendValidation: (ModalViewController, @escaping () -> Bool) -> Bool = { _, _ in false }
    public var attachPreviewJourney: (ModalViewController, AnalyticsMediaJourney) -> Void = { _, journey in journey.discard() }
    public var applyMessageEntities: ([MessageTextEntity], String, any AccountContextProtocol, StoryMessageEntitiesOptions) -> NSAttributedString = { _, text, _, options in
        NSAttributedString.initialize(string: text, color: options.textColor, font: .normal(options.fontSize))
    }
    public var detectStoryLinks: (NSMutableAttributedString, any AccountContextProtocol) -> Void = { _, _ in }
    public var generateMentionEntities: (String) -> [MessageTextEntity] = { _ in [] }
    public var formatRelativeTimestamp: (Int32, Int32) -> String = { timestamp, _ in
        DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }
    public let generateTheme: (ColorPalette, TelegramTheme?, Bool, CGFloat, ThemeWallpaper) -> TelegramPresentationTheme
    public let findShareModal: (ModalViewController?) -> ModalViewController?
    public let executeInAppLink: (Any, @escaping (Bool) -> Void) -> Void

    public init(generateLiveStreamBadge: @escaping (CGFloat, NSColor?) -> CGImage,
                generateTheme: @escaping (ColorPalette, TelegramTheme?, Bool, CGFloat, ThemeWallpaper) -> TelegramPresentationTheme,
                findShareModal: @escaping (ModalViewController?) -> ModalViewController?,
                executeInAppLink: @escaping (Any, @escaping (Bool) -> Void) -> Void) {
        self.generateLiveStreamBadge = generateLiveStreamBadge
        self.generateTheme = generateTheme
        self.findShareModal = findShareModal
        self.executeInAppLink = executeInAppLink
    }

    private static var _shared: StoriesHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: StoriesHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("StoriesHooks.install must be called before stories screens are used")
        return .placeholder
    }

    public static func install(_ hooks: StoriesHooks) {
        assert(Thread.isMainThread, "StoriesHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = StoriesHooks(generateLiveStreamBadge: { _, _ in
        generateImage(NSMakeSize(1, 1), rotatedContext: { size, ctx in
            ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        })!
    }, generateTheme: { _, _, _, _, _ in
        theme
    }, findShareModal: { _ in
        nil
    }, executeInAppLink: { _, _ in
    })
}

public extension AppAction where Input == Void, Output == AvailableReactions? {
    static var storiesAvailableReactions: Self { .init("stories.availableReactions") }
}

public extension AppAction where Input == Void, Output == Signal<AvailableReactions?, NoError> {
    static var storiesReactionsState: Self { .init("stories.reactionsState") }
}
