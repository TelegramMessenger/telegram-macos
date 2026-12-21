import AppAnalytics
import ChatModeTypes
import Foundation
import CoreGraphics
import InputView
import LoomUI
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public protocol ShareSelectCallbackObject: ShareObject {}

public protocol ShareAutoDeletionPicker: AnyObject { var autoDeletionTimeout: Int32 { get } }

public protocol ShareObjectPrefill: AnyObject {
    var initialComment: String { get }
    var previewImage: CGImage? { get }
}

public protocol ShareCommentAssistant: AnyObject {
    var emojiController: LoomScreenHost? { get }
    func updateMentions(state: ChatTextInputState, groupPeers: [Peer], in view: LoomView, anchor: LoomPresentationHost)
    func clearMentions(in view: LoomView, anchor: LoomPresentationHost, animated: Bool)
    func close()
}

public extension AppAction where Input == (ChatLocation, ChatInitialAction?), Output == LoomScreenHost {
    static var shareMakeChatController: Self { .init("share.makeChatController") }
}

public struct ShareUIHooks {
    public var makeCommentAssistant: (any AccountContextProtocol, TelegramPresentationTheme?, AnalyticsContext, @escaping (String, String?) -> Void, @escaping (String, [ChatTextInputAttribute]) -> Void) -> (any ShareCommentAssistant)? = { _, _, _, _, _ in nil }
    public var openForumTopic: (Int64, PeerId, any AccountContextProtocol, ChatInitialAction?, Bool, AnalyticsContext?) -> Signal<Bool, NoError> = { _, _, _, _, _, _ in .single(false) }
    public var clearChatSelection: (LoomNavigationHost) -> Void = { _ in }
    public var tryApplyReplyInCurrentChat: (LoomNavigationHost, PeerId, EngineMessageReplySubject) -> Bool = { _, _, _ in false }
    public var tryApplyForwardInCurrentChat: (LoomNavigationHost, PeerId?, [MessageId], ChatTextInputState?, AnalyticsContext) -> Bool = { _, _, _, _, _ in false }
    public var hasChatController: (LoomNavigationHost, PeerId) -> Bool = { _, _ in false }
    public var inheritChatAnalyticsContext: (LoomScreenHost, AnalyticsContext) -> Void = { _, _ in }
    public var canForwardMessageToPeer: (Message, Peer) -> Bool = { _, _ in false }
    public init() {}
    private static var _shared: ShareUIHooks?
    public static var shared: ShareUIHooks {
        guard let value = _shared else { preconditionFailure("ShareUIHooks.install must be called before share screens are used") }
        return value
    }

    public static func install(_ hooks: ShareUIHooks) {
        assert(Thread.isMainThread, "ShareUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}
