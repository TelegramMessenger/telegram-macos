import InputTextView
import Foundation
import AppAnalytics
import Strings
import LoomCore; import PlatformServices; import LoomSignalBridge
import SwiftSignalKit
import TelegramCore
import TelegramContext
import ChatModeTypes
import LoomUI
import InputDataUI

enum GalleryAppActions {
    static func showShareObserved(_ context: any AccountContextProtocol, _ message: EngineRawMessage, _ messages: [EngineRawMessage]?, _ window: PlatformWindow, analyticsContext: AnalyticsContext) {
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
    public static var savedGifs: (TelegramEngine) -> Signal<[RecentMediaItem], NoError> = { _ in .single([]) }
    #if DEBUG
    public static var openLoomSource: ((String, String) -> Void)?
    private static let preview = MetaDisposable()

    static func previewLoomFile(_ context: any AccountContextProtocol, _ file: TelegramMediaFile) -> Bool {
        guard let openLoomSource, let name = file.fileName, LoomFile.canOpen(fileName: name) else { return false }
        let data = context.engine.resources.data(resource: EngineMediaResource(file.resource))
        preview.set((data |> filter(\.isComplete) |> take(1) |> deliverOnMainQueue).start(next: { data in
            guard let bytes = data.read(), let source = try? LoomFile.source(bytes, fileName: name) else { return }
            openLoomSource(source, name)
        }))
        return true
    }
    #endif

    public static func install() {
        AppActions.register(.galleryOpen) { openGallery(context: $0, $1.0, from: $1.1, $1.2) }
    }
}
