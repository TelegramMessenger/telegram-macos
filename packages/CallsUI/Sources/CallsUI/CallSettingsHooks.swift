import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import InputDataUI

public struct CallSettingsHooks {
    public let devicesContext: (any SharedAccountContextProtocol) -> DevicesContext
    public let loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment?

    public init(devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext, loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment?) {
        self.devicesContext = devicesContext
        self.loomEnvironment = loomEnvironment
    }

    private static var value: CallSettingsHooks?

    public static var shared: CallSettingsHooks {
        guard let value = value else {
            preconditionFailure("CallSettingsHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: CallSettingsHooks) {
        self.value = hooks
    }
}
