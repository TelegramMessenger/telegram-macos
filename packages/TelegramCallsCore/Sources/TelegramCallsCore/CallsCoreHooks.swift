import Cocoa
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import TgVoipWebrtc
import AVFoundation
import SystemPermissions
import ProxyUtils

public extension AppAction where Input == (any SharedAccountContextProtocol, PresentationGroupCallImpl, Window), Output == Void {
    static var callsCorePresentUpgradedConferenceCall: Self { .init("callsCore.presentUpgradedConferenceCall") }
}

public extension AppAction where Input == Void, Output == AccountGroupCallContextCacheImpl {
    static var callsCoreCachedGroupCallContexts: Self { .init("callsCore.cachedGroupCallContexts") }
}

public struct CallsCoreHooks {
    public let presentScreenCapturePicker: (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (VideoSourceMac, Bool) -> Void) -> NSWindow?
    public let showCall: (PCallSession) -> Void
    public let removeCall: (PCallSession) -> Void
    public let accountContext: (AccountRecordId) -> (any AccountContextProtocol)?
    public let activeWindow: () -> Window?
    public let devicesContext: (any SharedAccountContextProtocol) -> DevicesContext
    public let alert: (Window, String) -> Void
    public let verifyAlert: (Window, String, String, String, String?, @escaping (Bool) -> Void) -> Void

    public init(presentScreenCapturePicker: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (VideoSourceMac, Bool) -> Void) -> NSWindow?,
                showCall: @escaping (PCallSession) -> Void,
                removeCall: @escaping (PCallSession) -> Void,
                accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?,
                activeWindow: @escaping () -> Window?,
                devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext,
                alert: @escaping (Window, String) -> Void,
                verifyAlert: @escaping (Window, String, String, String, String?, @escaping (Bool) -> Void) -> Void) {
        self.presentScreenCapturePicker = presentScreenCapturePicker
        self.showCall = showCall
        self.removeCall = removeCall
        self.accountContext = accountContext
        self.activeWindow = activeWindow
        self.devicesContext = devicesContext
        self.alert = alert
        self.verifyAlert = verifyAlert
    }

    private static var value: CallsCoreHooks?

    public static var shared: CallsCoreHooks {
        guard let value = value else {
            preconditionFailure("CallsCoreHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: CallsCoreHooks) {
        self.value = hooks
    }
}

public func installCallsCoreHooks(_ hooks: CallsCoreHooks) {
    CallsCoreHooks.install(hooks)
}
