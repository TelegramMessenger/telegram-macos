import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import ChatUI
import EntertainmentUI
import TelegramTheme
import ChatModeTypes

public protocol ShareSelectCallbackObject: ShareObject {

}

public extension AppAction where Input == (ChatLocation, ChatInitialAction?), Output == ChatInterfaceController {
    static var shareMakeChatController: Self { .init("share.makeChatController") }
    static var shareMakeChatAdditionController: Self { .init("share.makeChatAdditionController") }
}

public struct ShareUIHooks {
    public let chatListFilterId: (ChatListFilter) -> Int32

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
