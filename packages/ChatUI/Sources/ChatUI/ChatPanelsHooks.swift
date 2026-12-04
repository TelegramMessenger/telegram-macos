import Foundation
import TelegramCore
import TelegramContext

public extension AppAction where Input == Void, Output == String {
    static var chatPanelsMeUrlHost: Self { .init("chatPanels.meUrlHost") }
}

public struct ChatPanelsHooks {
    public let stringForGroupPermission: (TelegramChatBannedRightsFlags, TelegramChannel?) -> String
    public let groupPermissionDependencies: (TelegramChatBannedRightsFlags) -> TelegramChatBannedRightsFlags

    public init(stringForGroupPermission: @escaping (TelegramChatBannedRightsFlags, TelegramChannel?) -> String,
                groupPermissionDependencies: @escaping (TelegramChatBannedRightsFlags) -> TelegramChatBannedRightsFlags) {
        self.stringForGroupPermission = stringForGroupPermission
        self.groupPermissionDependencies = groupPermissionDependencies
    }

    private static var _shared: ChatPanelsHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ChatPanelsHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("ChatPanelsHooks.install must be called before chat panels are used")
        return .placeholder
    }

    public static func install(_ hooks: ChatPanelsHooks) {
        assert(Thread.isMainThread, "ChatPanelsHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = ChatPanelsHooks(stringForGroupPermission: { _, _ in
        ""
    }, groupPermissionDependencies: { _ in
        []
    })
}
