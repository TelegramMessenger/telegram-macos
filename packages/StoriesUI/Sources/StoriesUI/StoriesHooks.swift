import InputDataUI
import InputView
import InputTextView
import LoomCore
import LoomUI
import Cocoa
import CoreLocation
import MapKit
import AppAnalytics
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import TelegramMedia

import ChatModeTypes
import TelegramTheme
import TelegramUtils

public typealias StoryPlayback = (
    key: String, close: () -> Void,
    viewers: (PeerId, EngineStoryItem) -> EngineStoryViewListContext,
    message: (MessageId) -> Signal<Bool, GetMessagesError>,
    peer: (PeerId) -> Signal<(EnginePeer, String), NoError>,
    link: (PeerId, Int32) -> Signal<String?, NoError>,
    delete: (PeerId, Int32) -> Signal<Never, DeleteStoriesError>,
    pin: (PeerId, EngineStoryItem) -> Signal<Never, UpdateStoriesArePinnedError>,
    react: (PeerId, EngineStoryItem, MessageReaction.Reaction?) -> Void,
    stealth: () -> Void, archive: (PeerId, Bool) -> Void, opened: (MessageId) -> Void
)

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
    var entertainmentController: LoomScreenHost { get }
    var emojiController: LoomScreenHost? { get }
    func update(chatInteraction: AnyObject)
    func updateEmojiPanel(chatInteraction: AnyObject)
}

public protocol StoryEmojiPopoverHost: AnyObject {
    func show(for anchor: LoomPresentationHost, insert: @escaping (Updated_ChatTextInputState) -> Void)
}

public enum StorySelectedReaction: Equatable {
    case builtin(String)
    case custom(Int64)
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

public protocol StoryDocumentPasteCoordinator: AnyObject {
    func paste(_ signal: Signal<RichTextPaste, NoError>, chatSession: any StoryChatSession, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void)
    func dispose()
}

public protocol StoryCaptionSuggestionsHost: AnyObject {
    func updateLayoutIfVisible(animated: Bool)
    func showMentions(_ peers: [Peer], in view: NSView, relativeView: NSView, animated: Bool)
    func dismiss(in view: NSView?, relativeView: NSView)
}

public typealias StorySendAs = (view: LoomView, update: ([SendAsPeer], PeerId, any StoryChatSession, Bool, CGFloat) -> Void)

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
    var onAppendAttributedText: ((Updated_ChatTextInputState) -> Void)? { get set }
    var onPresentPreviewSenderWithJourney: (([URL], Bool, Updated_ChatTextInputState?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)? { get set }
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
    func appendText(_ text: Updated_ChatTextInputState)
    func clean()
    func invalidateDocumentPastes()
    func captureDeferredSendAction() -> StoryDeferredSendAction
    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext
    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney?
    func showPreviewSender(_ urls: [URL], asMedia: Bool, caption: Updated_ChatTextInputState?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?)
    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?)
    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?)
    func attachFile()
    func attachPhotoOrVideo(_ type: StoryAttachMediaType?)
    func processPasteboard(_ pasteboard: PlatformPasteboard, window: Window) -> Bool
    func updateInputContext(in container: NSView, relativeView: NSView, animated: Bool, updatedSize: @escaping (NSSize, Bool) -> Void, onDisappear: @escaping () -> Void)
}

private final class PlaceholderStoryDocumentPasteCoordinator: StoryDocumentPasteCoordinator {
    func paste(_ signal: Signal<RichTextPaste, NoError>, chatSession: any StoryChatSession, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {}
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
    var onAppendAttributedText: ((Updated_ChatTextInputState) -> Void)?
    var onPresentPreviewSenderWithJourney: (([URL], Bool, Updated_ChatTextInputState?, AnalyticsContext?, AnalyticsMediaJourney?) -> Void)?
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
    func appendText(_ text: Updated_ChatTextInputState) {}
    func clean() {}
    func invalidateDocumentPastes() {}
    func captureDeferredSendAction() -> StoryDeferredSendAction {
        StoryDeferredSendAction(isAvailable: { false }, takeIfCurrent: { false })
    }
    func captureAnalyticsContext(inherited: AnalyticsContext?, sourcePeerId: PeerId?) -> AnalyticsContext {
        inherited ?? Analytics.shared.unresolvedContext()
    }
    func makeMediaAnalyticsJourney(context: AnalyticsContext, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode) -> AnalyticsMediaJourney? { nil }
    func showPreviewSender(_ urls: [URL], asMedia: Bool, caption: Updated_ChatTextInputState?, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
        journey?.discard()
    }
    func sendMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?) {}
    func sendRecordingMediaObserved(_ medias: [MediaSenderContainer], analyticsContext: AnalyticsContext?, request: AnalyticsRecordingRequest?) {
        request?.end()
    }
    func attachFile() {}
    func attachPhotoOrVideo(_ type: StoryAttachMediaType?) {}
    func processPasteboard(_ pasteboard: PlatformPasteboard, window: Window) -> Bool { false }
    func updateInputContext(in container: NSView, relativeView: NSView, animated: Bool, updatedSize: @escaping (NSSize, Bool) -> Void, onDisappear: @escaping () -> Void) {}
}

public extension AppAction where Input == Void, Output == Void {
    static var storiesPushMyStories: Self { .init("stories.pushMyStories") }
}

public extension AppAction where Input == (StoryListContext, PeerId, StoryInitialIndex?, AnalyticsContext?), Output == Void {
    static var storiesShowListStory: Self { .init("stories.showListStory") }
}

public extension AppAction where Input == (CGImage, StoryCanvasSetup, (any StoryCanvasEdits)?, ((any StoryCanvasEdits)?) -> Void, () -> Void), Output == LoomScreenHost? {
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

enum StoriesAppActions {
    static func showListStoryObserved(_ context: any AccountContextProtocol, _ listContext: StoryListContext, _ peerId: PeerId, _ initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        if let initialId { origin = origin.restricting(peerId: initialId.peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.storiesShowListStory, context, (listContext, peerId, initialId, origin))
    }
}

public struct StoriesHooks {
    public var storyMedia: ((any AccountContextProtocol, StoryMediaInput) -> StoryMediaData?)?
    public var storyPost: ((any AccountContextProtocol, StoryPostInput) -> (key: String, close: () -> Void)?)?
    public var storyViewers: ((any AccountContextProtocol, StoryViewerInput) -> (key: String, close: () -> Void)?)?
    public var resolveStory: ((any AccountContextProtocol, StoryId) -> Signal<StoryId?, NoError>)?
    public var storyViewer: ((any AccountContextProtocol, @escaping (@escaping (Value) -> Void) -> () -> Void, @escaping (String, String) -> Void) -> StoryPlayback?)?
    public var storyEditor: ((any AccountContextProtocol, @escaping (@escaping (Value) -> Void) -> () -> Void, @escaping ([Peer]) -> Void) -> (String, () -> Void)?)?
    public var storySearch: ((any AccountContextProtocol, SearchStoryListContext.Source, SearchStoryListContext?, @escaping StoryImageBindings) -> (key: String, list: SearchStoryListContext, close: () -> Void)?)?
    public var storyAlbum: ((any AccountContextProtocol, StoryAlbumInput) -> (key: String, close: () -> Void)?)?
    public var restoreStoryCanvas: ((Data) throws -> any StoryCanvasEdits)?
    public var makeStoryCameraInset: ((CGImage, CGRect, CGSize) -> (any StoryCanvasEdits)?)?
    public var reverseGeocodeCityStreet: ((Double, Double) -> Signal<(city: String?, street: String?), NoError>)?
    public var configureLocationPinMap: ((MKMapView, CLLocationCoordinate2D) -> Void)?
    public var dequeueLocationPinView: ((MKMapView, MKAnnotation) -> MKAnnotationView?)?
    public var fixUndefinedEmojies: (String, [MessageTextEntity]) -> (text: String, entities: [MessageTextEntity]) = { ($0, $1) }
    public var selectStoryPrivacyPeers: (Window, any AccountContextProtocol, String, TelegramPresentationTheme, Set<PeerId>) -> Signal<[PeerId], NoError> = { _, _, _, _, _ in .complete() }
    public var makeStoryEntertainment: (any AccountContextProtocol, NSSize, TelegramPresentationTheme, AnalyticsContext) -> (any StoryEntertainmentHost)? = { _, _, _, _ in nil }
    public var makeStoryEmojiPopover: (any AccountContextProtocol, TelegramPresentationTheme) -> (any StoryEmojiPopoverHost)? = { _, _ in nil }
    public var showStoryReactionsWindow: (any AccountContextProtocol, PeerId, [StorySelectedReaction], NSView, TelegramPresentationTheme, String, @escaping (TelegramMediaFile, NSRect?) -> Void, @escaping () -> Void) -> Void = { _, _, _, _, _, _, _, _ in }
    public var animatedEmojies: (any AccountContextProtocol, [String]) -> Signal<[String: StickerPackItem], NoError> = { _, _ in .single([:]) }
    public var emojiesReactions: (any AccountContextProtocol, Int) -> Signal<ItemCollectionsView, NoError> = { _, _ in .complete() }
    public var startStoryRecording: (any AccountContextProtocol, AnalyticsContext, AnalyticsRecordingJourney, Bool, Bool, @escaping ([MediaSenderContainer]) -> Void, (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?, @escaping () -> Void) -> (any StoryRecordingSession)? = { _, _, _, _, _, _, _, _ in nil }
    public var closeStoryVideoRecorder: () -> Void = {}
    public var showStarsTopupPurchase: (any AccountContextProtocol, EnginePeer, Int64, Window) -> Void = { _, _, _, _ in }
    public var makeStoryChatSession: (any AccountContextProtocol, AnalyticsContext) -> any StoryChatSession = { context, _ in PlaceholderStoryChatSession(context: context) }
    public var makeStoryCaptionSuggestions: (any AccountContextProtocol, @escaping () -> CGFloat, @escaping (Peer) -> Void) -> (any StoryCaptionSuggestionsHost)? = { _, _, _ in nil }
    public var makeStorySendAsView: (any StoryChatSession) -> StorySendAs? = { _ in nil }
    public var makeStoryDocumentPasteCoordinator: () -> any StoryDocumentPasteCoordinator = { PlaceholderStoryDocumentPasteCoordinator() }
    public var pasteboardRichText: (PlatformPasteboard) -> Signal<RichTextPaste, NoError>? = { _ in nil }
    public var makeStoryReactionsList: (any AccountContextProtocol, [ContextReaction], Int, Bool, TelegramPresentationTheme, @escaping (MessageReaction.Reaction, CGRect?) -> Void, ((NSView) -> Void)?) -> (Window, any StoryReactionsListHost)? = { _, _, _, _, _, _, _ in nil }
    public var makeSeenPeerMenuItem: (String, Peer, any AccountContextProtocol, @escaping () -> Void) -> ContextMenuItem = { title, _, _, handler in ContextMenuItem(title, handler: handler) }
    public var openStoryChat: (any AccountContextProtocol, PeerId, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in }
    public var bindPreviewSendValidation: (ModalPresentable, @escaping () -> Bool) -> Bool = { _, _ in false }
    public var attachPreviewJourney: (ModalPresentable, AnalyticsMediaJourney) -> Void = { _, journey in journey.discard() }
    public let executeInAppLink: (Any, @escaping (Bool) -> Void) -> Void

    public init(executeInAppLink: @escaping (Any, @escaping (Bool) -> Void) -> Void) {
        self.executeInAppLink = executeInAppLink
    }

    private static var _shared: StoriesHooks?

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

    public static let placeholder = StoriesHooks(executeInAppLink: { _, _ in })
}
