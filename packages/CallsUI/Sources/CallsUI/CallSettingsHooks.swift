import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCallsCore
import TelegramTheme
import InputDataUI

public struct CallSettingsHooks {
    public let devicesContext: (any SharedAccountContextProtocol) -> DevicesContext
    public let loomEnvironment: (TelegramPresentationTheme) -> LoomUIEnvironment?
    public let chatMessagePhoto: (Account, ImageMediaReference, Peer, CGFloat) -> Signal<ImageDataTransformation, NoError>

    public init(devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext, loomEnvironment: @escaping (TelegramPresentationTheme) -> LoomUIEnvironment?, chatMessagePhoto: @escaping (Account, ImageMediaReference, Peer, CGFloat) -> Signal<ImageDataTransformation, NoError> = { _, _, _, _ in .complete() }) {
        self.devicesContext = devicesContext
        self.loomEnvironment = loomEnvironment
        self.chatMessagePhoto = chatMessagePhoto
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
