import InputTextView
import Foundation
import AppAnalytics
import Strings
import LoomCore; import PlatformServices; import LoomSignalBridge
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import ChatModeTypes
import LoomUI
import InputDataUI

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
    public var previewLoomFile: (any AccountContextProtocol, Media) -> Bool = { _, _ in false }
    public var addCaptureExclusion: (any AccountContextProtocol, PlatformWindow, PlatformHost) -> (() -> Void)? = { _, _, _ in nil }
    public var reapplyCaptureExclusion: (any AccountContextProtocol, PlatformWindow) -> Void = { _, _ in }

    public init(executeLink: @escaping (Any, @escaping (Bool) -> Void) -> Void) {
        self.executeLink = executeLink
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

    public static let placeholder = GalleryHooks(executeLink: { _, _ in })
}
