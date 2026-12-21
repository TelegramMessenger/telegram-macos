import Foundation
import AppAnalytics
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes
import TelegramMedia

public protocol ChatMediaParentRowItem: AnyObject {
    var peer: Peer? { get }
    var chatInteraction: ChatInteraction { get }
}

public enum ChatMediaStickerPackPreviewSource : Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)
}

public struct ChatMediaUIHooks {
    public let getAudioPlayer: ((any AccountContextProtocol)?) -> APController?
    public let showQuickLookPreview: (any AccountContextProtocol, Media, ChatHistoryEntryId?, ChatLoomHistoryModel?) -> Void
    private let presentStickerPack: (any AccountContextProtocol, PeerId?, [ChatMediaStickerPackPreviewSource], AnalyticsContext?) -> Bool

    @discardableResult
    public func showStickerPack(_ context: any AccountContextProtocol, _ peerId: PeerId?, _ sources: [ChatMediaStickerPackPreviewSource], analyticsContext: AnalyticsContext? = nil) -> Bool {
        guard let analyticsContext else { return presentStickerPack(context, peerId, sources, nil) }
        return withChatPresentation(context, peerId ?? context.peerId, inherited: analyticsContext) { presentStickerPack(context, peerId, sources, $0) }
    }

    public init(getAudioPlayer: @escaping ((any AccountContextProtocol)?) -> APController?,
                showQuickLookPreview: @escaping (any AccountContextProtocol, Media, ChatHistoryEntryId?, ChatLoomHistoryModel?) -> Void,
                presentStickerPack: @escaping (any AccountContextProtocol, PeerId?, [ChatMediaStickerPackPreviewSource], AnalyticsContext?) -> Bool) {
        self.getAudioPlayer = getAudioPlayer
        self.showQuickLookPreview = showQuickLookPreview
        self.presentStickerPack = presentStickerPack
    }

    private static var _shared: ChatMediaUIHooks?

    public static var shared: ChatMediaUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChatMediaUIHooks.install must be called before chat media views are used")
        return .placeholder
    }

    public static func install(_ hooks: ChatMediaUIHooks) {
        assert(Thread.isMainThread, "ChatMediaUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = ChatMediaUIHooks(getAudioPlayer: { _ in
        nil
    }, showQuickLookPreview: { _, _, _, _ in
    }, presentStickerPack: { _, _, _, _ in
        false
    })
}
