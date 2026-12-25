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
import InputDataUI

public protocol GalleryMediaPlaybackControl: AnyObject {
    var play: () -> Bool { get set }
    var pause: () -> Bool { get set }
    var togglePlayPause: () -> Bool { get set }
    func activate()
    func updateControlsAvaiability(nextEnabled: Bool, prevEnabled: Bool, seekEnabled: Bool)
    func setupNowPlaying(videoTitle: String, status: MediaPlayerStatus)
    func clearNowPlaying()
}

public extension AppAction where Input == (Message, MessageTextEntityType, String, () -> Void), Output == Any? {
    static var galleryCaptionLink: Self { .init("gallery.captionLink") }
}

public extension AppAction where Input == Message, Output == Bool {
    static var galleryCanSendHere: Self { .init("gallery.canSendHere") }
}

public extension AppAction where Input == String, Output == Void {
    static var gallerySendHere: Self { .init("gallery.sendHere") }
}

public extension AppAction where Input == Void, Output == Void {
    static var galleryOpenDownloadSearch: Self { .init("gallery.openDownloadSearch") }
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
        let journey = AnalyticsShareJourney(context: origin.context, entry: messages == nil ? .gallerySelection : .galleryGroup, source: .mediaViewer)
        let request: [String: Any] = ["request": ShareRequest.messages(message, group: messages ?? [], copied: nil), "analyticsContext": origin.context, "shareJourney": journey]
        if LoomScreens.present("share.modal", context: context, native: request, window: window) == nil { journey.discard() }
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
    public var previewLoomFile: (any AccountContextProtocol, Media) -> Bool = { _, _ in false }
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
        AppActions.register(.featureShowSavedToDownloads) { _ = showSaveModal(for: $1.0, context: $0, animation: .success_saved, shouldBlur: false, kind: $1.1, onReveal: $1.2, delay: 3.0).start() }
        AppActions.register(.galleryOpen) { openGallery(context: $0, $1.0, from: $1.1, $1.2) }
    }

    public static let placeholder = GalleryHooks(
        executeLink: { _, _ in },
        pauseGlobalAudio: { _ in false },
        resumeGlobalAudio: { _ in }
    )
}
