import Cocoa
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaUtils
import TelegramVoip
import TgVoipWebrtc
import AVFoundation
import SystemPermissions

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
    public let isCallVideoOptimized: () -> Bool
    public let makeMetalVideoSource: (Signal<OngoingGroupCallContext.VideoFrameData, NoError>) -> AnyObject?
    public let makeMetalVideoView: (AnyObject) -> PresentationCallVideoView?

    public init(presentScreenCapturePicker: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (VideoSourceMac, Bool) -> Void) -> NSWindow?,
                showCall: @escaping (PCallSession) -> Void,
                removeCall: @escaping (PCallSession) -> Void,
                accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?,
                activeWindow: @escaping () -> Window?,
                devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext,
                alert: @escaping (Window, String) -> Void,
                verifyAlert: @escaping (Window, String, String, String, String?, @escaping (Bool) -> Void) -> Void,
                isCallVideoOptimized: @escaping () -> Bool = { true },
                makeMetalVideoSource: @escaping (Signal<OngoingGroupCallContext.VideoFrameData, NoError>) -> AnyObject? = { _ in nil },
                makeMetalVideoView: @escaping (AnyObject) -> PresentationCallVideoView? = { _ in nil }) {
        self.presentScreenCapturePicker = presentScreenCapturePicker
        self.showCall = showCall
        self.removeCall = removeCall
        self.accountContext = accountContext
        self.activeWindow = activeWindow
        self.devicesContext = devicesContext
        self.alert = alert
        self.verifyAlert = verifyAlert
        self.isCallVideoOptimized = isCallVideoOptimized
        self.makeMetalVideoSource = makeMetalVideoSource
        self.makeMetalVideoView = makeMetalVideoView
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
