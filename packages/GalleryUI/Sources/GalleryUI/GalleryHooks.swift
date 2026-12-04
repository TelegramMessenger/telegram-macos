import Cocoa
import AppAnalytics
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import LocalAnimations
import ChatModeTypes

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
