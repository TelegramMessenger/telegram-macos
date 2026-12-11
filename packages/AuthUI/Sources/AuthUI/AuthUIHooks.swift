import Cocoa
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramContext

public enum AuthInAppLink {
    case external(link: String, Bool)
}

public extension AppAction where Input == ChatLocation, Output == ViewController {
    static var authMakeChatController: Self { .init("auth.makeChatController") }
}

public extension AppAction where Input == (AccountWithInfo, Bool, (() -> Void)?), Output == ContextMenuItem {
    static var authMakeAccountMenuItem: Self { .init("auth.makeAccountMenuItem") }
}

public extension AppAction where Input == Set<String>, Output == Signal<[String: StickerPackItem], NoError> {
    static var authAnimatedEmojies: Self { .init("auth.animatedEmojies") }
}

public extension AppAction where Input == (PeerId, () -> Void), Output == Void {
    static var authConfirmLockdownChatNavigation: Self { .init("auth.confirmLockdownChatNavigation") }
}

public struct AuthUIHooks {
    public let executeInApp: (AuthInAppLink) -> Void
    public let makeUpdateContext: (any SharedAccountContextProtocol) -> AuthUpdateLoomLibrary.Context?

    public init(executeInApp: @escaping (AuthInAppLink) -> Void,
                makeUpdateContext: @escaping (any SharedAccountContextProtocol) -> AuthUpdateLoomLibrary.Context?) {
        self.executeInApp = executeInApp
        self.makeUpdateContext = makeUpdateContext
    }

    private static var _shared: AuthUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: AuthUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("AuthUIHooks.install must be called before auth screens are used")
        return .placeholder
    }

    public static func install(_ hooks: AuthUIHooks) {
        assert(Thread.isMainThread, "AuthUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = AuthUIHooks(executeInApp: { _ in
    }, makeUpdateContext: { _ in
        nil
    })
}
