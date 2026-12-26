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

public enum GalleryHooks {
    public static var executeLink: (Any, @escaping (Bool) -> Void) -> Void = { _, _ in }
    public static var previewLoomFile: (any AccountContextProtocol, Media) -> Bool = { _, _ in false }
    public static var addCaptureExclusion: (any AccountContextProtocol, PlatformWindow, PlatformHost) -> (() -> Void)? = { _, _, _ in nil }
    public static var reapplyCaptureExclusion: (any AccountContextProtocol, PlatformWindow) -> Void = { _, _ in }

    public static func install() {
        AppActions.register(.galleryOpen) { openGallery(context: $0, $1.0, from: $1.1, $1.2) }
    }
}
