import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputDataUI

public struct ProxyHooks {
    public let currentContext: () -> (any AccountContextProtocol)?
    public let loomUI: () -> LoomUIEnvironment?

    public init(currentContext: @escaping () -> (any AccountContextProtocol)?, loomUI: @escaping () -> LoomUIEnvironment?) {
        self.currentContext = currentContext
        self.loomUI = loomUI
    }

    private static var value: ProxyHooks?

    public static var shared: ProxyHooks {
        guard let value = value else {
            preconditionFailure("ProxyHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: ProxyHooks) {
        self.value = hooks
    }
}

public func installProxyHooks(_ hooks: ProxyHooks) {
    ProxyHooks.install(hooks)
}
