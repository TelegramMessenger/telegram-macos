import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils

public extension AppAction where Input == (String, String, String?, (PeerId?) -> Void), Output == ModalViewController? {
    static var selectPeersMakeCreateBotModalController: Self { .init("selectPeers.makeCreateBotModalController") }
}

public extension AppAction where Input == ([PeerId], CreateGroupRequires, (PeerId) -> Void), Output == Void {
    static var selectPeersCreateGroupDirectly: Self { .init("selectPeers.createGroupDirectly") }
}

public extension AppAction where Input == (CreateChannelRequires, (PeerId) -> Void), Output == ViewController? {
    static var selectPeersMakeCreateChannelController: Self { .init("selectPeers.makeCreateChannelController") }
}

public extension AppAction where Input == (NavigationViewController?, ChatLocation), Output == Void {
    static var selectPeersNavigateToChat: Self { .init("selectPeers.navigateToChat") }
}

public struct SelectPeersHooks {
    public let stringForRight: (TelegramChatAdminRightsFlags, Bool, TelegramChatBannedRights?) -> String

    public init(stringForRight: @escaping (TelegramChatAdminRightsFlags, Bool, TelegramChatBannedRights?) -> String) {
        self.stringForRight = stringForRight
    }

    private static var _shared: SelectPeersHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: SelectPeersHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SelectPeersHooks.install must be called before the bot peer request screens are used")
        return .placeholder
    }

    public static func install(_ hooks: SelectPeersHooks) {
        assert(Thread.isMainThread, "SelectPeersHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = SelectPeersHooks(stringForRight: { _, _, _ in
        ""
    })
}
