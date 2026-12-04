import InputDataUI
import Cocoa
import CoreLocation
import MapKit
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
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
