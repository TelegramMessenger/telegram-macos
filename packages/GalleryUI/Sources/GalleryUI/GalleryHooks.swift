import InputTextView
import Foundation
import AppAnalytics
import Strings
import LoomCore; import PlatformServices; import LoomSignalBridge
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import MediaPlayerCore
import ChatModeTypes
import LoomUI

public struct GalleryInstantMedia: ValueEquatable {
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

public extension AppAction where Input == (Message, [Message]?, PlatformWindow, AnalyticsContext), Output == Void {
    static var galleryShowShare: Self { .init("gallery.showShare") }
}

public extension AppAction where Input == (Message, MessageTextEntityType, String, () -> Void), Output == Any? {
    static var galleryCaptionLink: Self { .init("gallery.captionLink") }
}

public extension AppAction where Input == PlatformWindow, Output == Void {
    static var galleryShowAdAbout: Self { .init("gallery.showAdAbout") }
}

public extension AppAction where Input == (String?, String, String, PlatformWindow), Output == Void {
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

enum GalleryAppActions {
    static func showShareObserved(_ context: any AccountContextProtocol, _ message: Message, _ messages: [Message]?, _ window: PlatformWindow, analyticsContext: AnalyticsContext) {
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
    public var makeMediaPlaybackControl: () -> (any GalleryMediaPlaybackControl)? = { nil }
    public var documentPreviewFormat: (String, String?) -> String? = { _, _ in nil }
    public var prepareDocumentPreview: (URL, String, @escaping ((data: Data, ext: String)?) -> Void) -> (() -> Void) = { _, _, completion in
        completion(nil)
        return {}
    }
    public var instantPageMedias: (TelegramMediaWebpage) -> [GalleryInstantMedia] = { _ in [] }
    public var addCaptureExclusion: (any AccountContextProtocol, PlatformWindow, PlatformHost) -> (() -> Void)? = { _, _, _ in nil }
    public var reapplyCaptureExclusion: (any AccountContextProtocol, PlatformWindow) -> Void = { _, _ in }

    public init(executeLink: @escaping (Any, @escaping (Bool) -> Void) -> Void,
                pauseGlobalAudio: @escaping (any AccountContextProtocol) -> Bool,
                resumeGlobalAudio: @escaping (any AccountContextProtocol) -> Void) {
        self.executeLink = executeLink
        self.pauseGlobalAudio = pauseGlobalAudio
        self.resumeGlobalAudio = resumeGlobalAudio
    }

    private static var _shared: GalleryHooks?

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
        resumeGlobalAudio: { _ in }
    )
}
