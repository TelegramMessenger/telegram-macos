import AppAnalytics
import IdentifiedEquatable
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum GalleryAppearType: Equatable {
    case alone, history, directory(MessageTags), profile(PeerId), secret, recentDownloaded, messages([Message])
}

public protocol GalleryContentInteractions: AnyObject {
    var timeCodeInitializer: Double? { get }
    var showMessage: (Message) -> Void { get }
    func remove_timeCodeInitializer()
}

public final class GalleryMessageInteractions: GalleryContentInteractions {
    public let timeCodeInitializer: Double? = nil
    public let showMessage: (Message) -> Void
    public init(showMessage: @escaping (Message) -> Void) { self.showMessage = showMessage }
    public func remove_timeCodeInitializer() {}
}

public struct GalleryInstantMedia: ValueEquatable {
    public let index: Int
    public let media: Media
    public let webpage: TelegramMediaWebpage
    public var pageId: AnyHashable?

    public init(index: Int, media: Media, webpage: TelegramMediaWebpage) {
        (self.index, self.media, self.webpage) = (index, media, webpage)
    }

    public func isValueEqual(to rhs: GalleryInstantMedia) -> Bool {
        index == rhs.index && media.isEqual(to: rhs.media)
    }
}

public enum GalleryOpening {
    case message(Message, type: GalleryAppearType = .alone, reversed: Bool = false, mode: ChatMode? = nil, location: ChatLocation? = nil,
                 holder: Atomic<ChatLocationContextHolder?>? = nil, cachedData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil)
    case media([Media], index: Int = 0, parent: Message, closed: ((Int32) -> Void)? = nil)
    case photos(PeerId, stableId: AnyHashable)
    case instant([GalleryInstantMedia], index: Int, stableId: AnyHashable? = nil, parent: Message? = nil)
    case file(TelegramMediaFile, Message)
}

public extension AppAction {
    static var moderateGroupMessages: AppAction<([Message], PlatformWindow, () -> Void), Bool> { .init("chat.moderateGroupMessages") }
    static var galleryOpen: AppAction<(GalleryOpening, InteractionContentViewProtocol?, (any GalleryContentInteractions)?), Void> { .init("gallery.open") }
}

public extension AccountContextProtocol {
    func openGallery(_ opening: GalleryOpening, from source: InteractionContentViewProtocol? = nil, interactions: (any GalleryContentInteractions)? = nil) {
        AppActions.perform(.galleryOpen, self, (opening, source, interactions))
    }
}
