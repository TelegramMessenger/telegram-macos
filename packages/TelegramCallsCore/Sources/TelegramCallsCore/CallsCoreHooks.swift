import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramVoip
import TgVoipWebrtc

public extension AppAction where Input == (any SharedAccountContextProtocol, PresentationGroupCallImpl, Window), Output == Void {
    static var callsCorePresentUpgradedConferenceCall: Self { .init("callsCore.presentUpgradedConferenceCall") }
}

public extension AppAction where Input == Void, Output == AccountGroupCallContextCacheImpl {
    static var callsCoreCachedGroupCallContexts: Self { .init("callsCore.cachedGroupCallContexts") }
}

public struct CallsCoreHooks {
    public let presentScreenCapturePicker: (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (VideoSourceMac, Bool) -> Void) -> PlatformWindow?
    public let showCall: (PCallSession) -> Void
    public let removeCall: (PCallSession) -> Void
    public let accountContext: (AccountRecordId) -> (any AccountContextProtocol)?
    public let activeWindow: () -> Window?
    public let devicesContext: (any SharedAccountContextProtocol) -> DevicesContext
    public let notice: (PlatformWindow, String, [String], @escaping (String?) -> Void) -> Void
    public let isMetalSupported: () -> Bool
    public let isCallVideoOptimized: () -> Bool
    public let makeMetalVideoSource: (Signal<OngoingGroupCallContext.VideoFrameData, NoError>) -> AnyObject?
    public let makeCallQueue: (Queue) -> OngoingCallThreadLocalContextQueueWebrtc

    public init(presentScreenCapturePicker: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (VideoSourceMac, Bool) -> Void) -> PlatformWindow?,
                showCall: @escaping (PCallSession) -> Void,
                removeCall: @escaping (PCallSession) -> Void,
                accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?,
                activeWindow: @escaping () -> Window?,
                devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext,
                notice: @escaping (PlatformWindow, String, [String], @escaping (String?) -> Void) -> Void,
                isMetalSupported: @escaping () -> Bool,
                isCallVideoOptimized: @escaping () -> Bool = { true },
                makeMetalVideoSource: @escaping (Signal<OngoingGroupCallContext.VideoFrameData, NoError>) -> AnyObject? = { _ in nil },
                makeCallQueue: @escaping (Queue) -> OngoingCallThreadLocalContextQueueWebrtc) {
        self.presentScreenCapturePicker = presentScreenCapturePicker
        self.showCall = showCall
        self.removeCall = removeCall
        self.accountContext = accountContext
        self.activeWindow = activeWindow
        self.devicesContext = devicesContext
        self.notice = notice
        self.isMetalSupported = isMetalSupported
        self.isCallVideoOptimized = isCallVideoOptimized
        self.makeMetalVideoSource = makeMetalVideoSource
        self.makeCallQueue = makeCallQueue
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
