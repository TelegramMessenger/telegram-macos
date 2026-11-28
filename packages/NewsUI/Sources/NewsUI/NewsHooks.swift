import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramCore

public struct NewsHooks {
    public let openMessage: (any AccountContextProtocol, MessageId, EngineFeedRecommendation?) -> Void
    public let openPeer: (any AccountContextProtocol, PeerId, EngineFeedRecommendation?) -> Void

    public var makePostContent: (any AccountContextProtocol, Message, CGFloat, @escaping (MessageId, EngineFeedAction) -> Void, @escaping (PeerId, MessageId?) -> Void) -> NewsNativePostContent? = { _, _, _, _, _ in nil }
    public var openGallery: (any AccountContextProtocol, [Media], Message, Int, NSView, @escaping (Int32) -> Void) -> Void = { _, _, _, _, _, _ in }
    public var forward: (any AccountContextProtocol, [MessageId], @escaping () -> Void) -> Void = { _, _, _ in }
    public var shareExternally: (URL, NSView, @escaping () -> Void) -> Void = { _, _, _ in }

    public init(openMessage: @escaping (any AccountContextProtocol, MessageId, EngineFeedRecommendation?) -> Void, openPeer: @escaping (any AccountContextProtocol, PeerId, EngineFeedRecommendation?) -> Void) {
        self.openMessage = openMessage
        self.openPeer = openPeer
    }

    private static var _shared: NewsHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: NewsHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("NewsHooks.install must be called before the news screen is used")
        return .placeholder
    }

    public static func install(_ hooks: NewsHooks) {
        assert(Thread.isMainThread, "NewsHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = NewsHooks(
        openMessage: { _, _, _ in },
        openPeer: { _, _, _ in }
    )
}
