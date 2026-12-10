import Cocoa
import AppAnalytics
import IdentifiedEquatable
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import MediaPlayerCore
import LocalAnimations
import ChatModeTypes
import LoomUI

public protocol GalleryPeerAvatars: AnyObject, LoomImageSource {
    func update(_ peers: [Peer])
}

private final class EmptyGalleryPeerAvatars: GalleryPeerAvatars {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func update(_ peers: [Peer]) {
    }
}

public struct GalleryInstantMedia: ValueEquatable, Identifiable {
    public let index: Int
    public let media: Media
    public let webpage: TelegramMediaWebpage
    public let url: AnyHashable?
    public let caption: RichText?
    public let credit: RichText?

    public init(index: Int, media: Media, webpage: TelegramMediaWebpage, url: AnyHashable?, caption: RichText?, credit: RichText?) {
        self.index = index
        self.media = media
        self.webpage = webpage
        self.url = url
        self.caption = caption
        self.credit = credit
    }

    public var stableId: Int {
        return index
    }

    public func isValueEqual(to rhs: GalleryInstantMedia) -> Bool {
        return self.index == rhs.index && self.media.isEqual(to: rhs.media) && self.url == rhs.url && self.caption == rhs.caption && self.credit == rhs.credit
    }
}

public struct GallerySecureIdDocument {
    public let resource: TelegramMediaResource
    public let documentIdHashValue: Int
    public let stableId: AnyHashable
    public let context: SecureIdAccessContext
    private let rawDocument: Any
    private let isRawEqual: (Any) -> Bool

    public init(resource: TelegramMediaResource, documentIdHashValue: Int, context: SecureIdAccessContext, stableId: AnyHashable, rawDocument: Any, isRawEqual: @escaping (Any) -> Bool) {
        self.resource = resource
        self.documentIdHashValue = documentIdHashValue
        self.stableId = stableId
        self.context = context
        self.rawDocument = rawDocument
        self.isRawEqual = isRawEqual
    }

    public func isDocumentEqual(to other: GallerySecureIdDocument) -> Bool {
        return self.isRawEqual(other.rawDocument)
    }

    public var image: TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
}

public protocol GalleryMediaPlaybackControl: AnyObject {
    var play: () -> Bool { get set }
    var pause: () -> Bool { get set }
    var togglePlayPause: () -> Bool { get set }
    func activate()
    func updateControlsAvaiability(nextEnabled: Bool, prevEnabled: Bool, seekEnabled: Bool)
    func setupNowPlaying(videoTitle: String, status: MediaPlayerStatus)
    func clearNowPlaying()
}

public protocol GalleryContentInteractions: AnyObject {
    var timeCodeInitializer: Double? { get }
    var showMessage: (Message) -> Void { get }
    func remove_timeCodeInitializer()
}

public extension AppAction where Input == (String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Output == Void {
    static var galleryOpenAdUrl: Self { .init("gallery.openAdUrl") }
}

public extension AppAction where Input == (PeerId, Bool, MessageId?, ChatInitialAction?), Output == Void {
    static var galleryOpenInfo: Self { .init("gallery.openInfo") }
}

public extension AppAction where Input == (Message, [Message]?, Window, AnalyticsContext), Output == Void {
    static var galleryShowShare: Self { .init("gallery.showShare") }
}

public extension AppAction where Input == (Message, [MessageTextEntity], String, () -> Void), Output == NSAttributedString {
    static var galleryMakeCaption: Self { .init("gallery.makeCaption") }
}

public extension AppAction where Input == Message, Output == NSAttributedString {
    static var galleryMakeAdMessageText: Self { .init("gallery.makeAdMessageText") }
}

public extension AppAction where Input == Window, Output == Void {
    static var galleryShowAdAbout: Self { .init("gallery.showAdAbout") }
}

public extension AppAction where Input == (String?, String, String, Window), Output == Void {
    static var galleryShowTranslate: Self { .init("gallery.showTranslate") }
}

public extension AppAction where Input == Message, Output == Bool {
    static var galleryCanSendHere: Self { .init("gallery.canSendHere") }
}

public extension AppAction where Input == String, Output == Void {
    static var gallerySendHere: Self { .init("gallery.sendHere") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var galleryOpenSharedMedia: Self { .init("gallery.openSharedMedia") }
}

public extension AppAction where Input == Void, Output == Void {
    static var galleryOpenDownloadSearch: Self { .init("gallery.openDownloadSearch") }
}

public extension AppAction where Input == (String, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, (Bool) -> Void), Output == Void {
    static var galleryOpenRecognizedLink: Self { .init("gallery.openRecognizedLink") }
}

public extension AppAction where Input == Message, Output == ((String) -> Void)? {
    static var galleryStickerSender: Self { .init("gallery.stickerSender") }
}

public enum GalleryAppActions {
    public static func showShareObserved(_ context: any AccountContextProtocol, _ message: Message, _ messages: [Message]?, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = GalleryAnalyticsContext(accountContext: context, inherited: analyticsContext)
        origin.restrict(messages: [message] + (messages ?? []))
        let presentation = origin.context.beginPresentation()
        defer { presentation.end() }
        AppActions.perform(.galleryShowShare, context, (message, messages, window, origin.context))
    }
}

public struct GalleryHooks {
    public let executeLink: (Any, @escaping (Bool) -> Void) -> Void
    public let pauseGlobalAudio: (any AccountContextProtocol) -> Bool
    public let resumeGlobalAudio: (any AccountContextProtocol) -> Void
    public let makeRateMenuItem: (CGFloat, CGFloat, CGFloat, CGFloat, @escaping (CGFloat, Bool) -> Void) -> ContextMenuItem
    public let isExternalVideoPlayable: (TelegramMediaWebpageLoadedContent) -> Bool
    public let fetchExternalVideo: (TelegramMediaWebpageLoadedContent) -> Disposable
    public let externalVideoStream: (TelegramMediaWebpageLoadedContent) -> Signal<String, NoError>
    public var makeMediaPlaybackControl: () -> (any GalleryMediaPlaybackControl)? = { nil }
    public var documentPreviewFormat: (String, String?) -> String? = { _, _ in nil }
    public var prepareDocumentPreview: (URL, String, @escaping ((data: Data, ext: String)?) -> Void) -> (() -> Void) = { _, _, completion in
        completion(nil)
        return {}
    }
    public var riskyFilesLockdownAllows: () -> Bool = { false }
    public var riskyFilesLockdownBlocks: () -> Bool = { true }
    public var confirmRiskyFilesLockdown: (Window, String, String, String, String, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, completion in
        completion(false)
    }
    public var instantPageMedias: (TelegramMediaWebpage) -> [GalleryInstantMedia] = { _ in [] }
    public var savePanel: (String, String, Window) -> Void = { _, _, _ in }
    public var opensWithoutHistory: (any AccountContextProtocol, PeerId) -> Bool = { _, _ in false }
    public var addCaptureExclusion: (any AccountContextProtocol, Window, NSView) -> (() -> Void)? = { _, _, _ in nil }
    public var reapplyCaptureExclusion: (any AccountContextProtocol, Window) -> Void = { _, _ in }
    public var makePeerAvatars: (Account, LoomImageSource?, @escaping (CGSize) -> NSFont) -> any GalleryPeerAvatars = { _, fallback, _ in EmptyGalleryPeerAvatars(fallback: fallback) }
    public var peerAvatarName: (PeerId) -> String = { "peer:\($0.toInt64())" }

    public init(executeLink: @escaping (Any, @escaping (Bool) -> Void) -> Void,
                pauseGlobalAudio: @escaping (any AccountContextProtocol) -> Bool,
                resumeGlobalAudio: @escaping (any AccountContextProtocol) -> Void,
                makeRateMenuItem: @escaping (CGFloat, CGFloat, CGFloat, CGFloat, @escaping (CGFloat, Bool) -> Void) -> ContextMenuItem,
                isExternalVideoPlayable: @escaping (TelegramMediaWebpageLoadedContent) -> Bool = { _ in false },
                fetchExternalVideo: @escaping (TelegramMediaWebpageLoadedContent) -> Disposable = { _ in EmptyDisposable },
                externalVideoStream: @escaping (TelegramMediaWebpageLoadedContent) -> Signal<String, NoError> = { _ in .complete() }) {
        self.executeLink = executeLink
        self.pauseGlobalAudio = pauseGlobalAudio
        self.resumeGlobalAudio = resumeGlobalAudio
        self.makeRateMenuItem = makeRateMenuItem
        self.isExternalVideoPlayable = isExternalVideoPlayable
        self.fetchExternalVideo = fetchExternalVideo
        self.externalVideoStream = externalVideoStream
    }

    private static var _shared: GalleryHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: GalleryHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("GalleryHooks.install must be called before the gallery is used")
        return .placeholder
    }

    public static func install(_ hooks: GalleryHooks) {
        assert(Thread.isMainThread, "GalleryHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = GalleryHooks(
        executeLink: { _, _ in },
        pauseGlobalAudio: { _ in false },
        resumeGlobalAudio: { _ in },
        makeRateMenuItem: { _, _, _, _, _ in ContextMenuItem("") }
    )
}
