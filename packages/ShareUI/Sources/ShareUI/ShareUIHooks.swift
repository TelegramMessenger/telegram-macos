import Cocoa
import AppAnalytics
import InputView
import LoomUI
import SwiftSignalKit
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramTheme
import ChatModeTypes

public protocol ShareSelectCallbackObject: ShareObject {

}

public protocol ShareCommentAssistant: AnyObject {
    var emojiController: ViewController? { get }
    func updateMentions(state: ChatTextInputState, groupPeers: [Peer], in view: LoomView, anchor: Control)
    func clearMentions(in view: LoomView, anchor: Control, animated: Bool)
    func close()
}

public extension AppAction where Input == (ChatLocation, ChatInitialAction?), Output == ViewController {
    static var shareMakeChatController: Self { .init("share.makeChatController") }
    static var shareMakeChatAdditionController: Self { .init("share.makeChatAdditionController") }
}

public struct ShareUIHooks {
    public let chatListFilterId: (ChatListFilter) -> Int32
    public var makeFolderImages: (any AccountContextProtocol) -> LoomImagePipeline = { _ in LoomImagePipeline() }
    public var makeCommentAssistant: (any AccountContextProtocol, TelegramPresentationTheme?, AnalyticsContext, @escaping (String, String?) -> Void, @escaping (String, [ChatTextInputAttribute]) -> Void) -> (any ShareCommentAssistant)? = { _, _, _, _, _ in nil }
    public var makeForumIconFile: (String, Int32, Bool) -> TelegramMediaFile? = { _, _, _ in nil }
    public var openForumTopic: (Int64, PeerId, any AccountContextProtocol, ChatInitialAction?, Bool, AnalyticsContext?) -> Signal<Bool, NoError> = { _, _, _, _, _, _ in .single(false) }
    public var clearChatSelection: (NavigationViewController) -> Void = { _ in }
    public var tryApplyReplyInCurrentChat: (NavigationViewController, PeerId, EngineMessageReplySubject) -> Bool = { _, _, _ in false }
    public var tryApplyForwardInCurrentChat: (NavigationViewController, PeerId?, [MessageId], ChatTextInputState?, AnalyticsContext) -> Bool = { _, _, _, _, _ in false }
    public var hasChatController: (NavigationViewController, PeerId) -> Bool = { _, _ in false }
    public var inheritChatAnalyticsContext: (ViewController, AnalyticsContext) -> Void = { _, _ in }
    public var canForwardMessageToPeer: (Message, Peer) -> Bool = { _, _ in false }
    public var forwardMessages: ([MessageId], any AccountContextProtocol, PeerId, EngineMessageReplySubject?, Int64?, Bool, Date?, PeerId?, StarsAmount?) -> Signal<[MessageId?], NoError> = { _, _, _, _, _, _, _, _, _ in .single([]) }
    public var enqueueMessage: (EnqueueMessage, any AccountContextProtocol, PeerId) -> Signal<[MessageId?], NoError> = { _, _, _ in .single([]) }
    public var enqueueMedia: (Media, any AccountContextProtocol, PeerId, EngineMessageReplySubject?, Int64?, Bool, Date?) -> Signal<[MessageId?], NoError> = { _, _, _, _, _, _, _ in .single([]) }

    public init(chatListFilterId: @escaping (ChatListFilter) -> Int32) {
        self.chatListFilterId = chatListFilterId
    }

    private static var _shared: ShareUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ShareUIHooks {
        if let value = _shared {
            return value
        }
        preconditionFailure("ShareUIHooks.install must be called before share screens are used")
    }

    public static func install(_ hooks: ShareUIHooks) {
        assert(Thread.isMainThread, "ShareUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}
