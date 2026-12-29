import AppAnalytics
import IdentifiedEquatable
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum GalleryAppearType: Equatable {
    case alone, history, directory(EngineMessage.Tags), profile(EnginePeer.Id), secret, recentDownloaded, messages([EngineRawMessage])
}

public protocol GalleryContentInteractions: AnyObject {
    var timeCodeInitializer: Double? { get }
    var showMessage: (EngineRawMessage) -> Void { get }
    func remove_timeCodeInitializer()
}

public final class GalleryMessageInteractions: GalleryContentInteractions {
    public let timeCodeInitializer: Double? = nil
    public let showMessage: (EngineRawMessage) -> Void
    public init(showMessage: @escaping (EngineRawMessage) -> Void) { self.showMessage = showMessage }
    public func remove_timeCodeInitializer() {}
}

public struct GalleryInstantMedia: ValueEquatable {
    public let index: Int
    public let media: EngineRawMedia
    public let webpage: TelegramMediaWebpage
    public var pageId: AnyHashable?

    public init(index: Int, media: EngineRawMedia, webpage: TelegramMediaWebpage) {
        (self.index, self.media, self.webpage) = (index, media, webpage)
    }

    public func isValueEqual(to rhs: GalleryInstantMedia) -> Bool {
        index == rhs.index && media.isEqual(to: rhs.media)
    }
}

public enum GalleryOpening {
    case message(EngineRawMessage, type: GalleryAppearType = .alone, reversed: Bool = false, mode: ChatMode? = nil, location: ChatLocation? = nil,
                 holder: Atomic<ChatLocationContextHolder?>? = nil, cachedData: EngineCachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil)
    case media([EngineRawMedia], index: Int = 0, parent: EngineRawMessage, closed: ((Int32) -> Void)? = nil)
    case photos(EnginePeer.Id, stableId: AnyHashable)
    case instant([GalleryInstantMedia], index: Int, stableId: AnyHashable? = nil, parent: EngineRawMessage? = nil)
    case file(TelegramMediaFile, EngineRawMessage)
}

public extension AppAction {
    static var moderateGroupMessages: AppAction<([EngineRawMessage], PlatformWindow, () -> Void), Bool> { .init("chat.moderateGroupMessages") }
    static var galleryOpen: AppAction<(GalleryOpening, InteractionContentViewProtocol?, (any GalleryContentInteractions)?), Void> { .init("gallery.open") }
}

public extension AccountContextProtocol {
    func openGallery(_ opening: GalleryOpening, from source: InteractionContentViewProtocol? = nil, interactions: (any GalleryContentInteractions)? = nil) {
        AppActions.perform(.galleryOpen, self, (opening, source, interactions))
    }
}
