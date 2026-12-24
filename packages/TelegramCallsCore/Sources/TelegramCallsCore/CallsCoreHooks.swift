import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import CallEngine
import MediaPlayerCore

public extension AppAction where Input == (any SharedAccountContextProtocol, PresentationGroupCall, PlatformWindow), Output == Void {
    static var callsCorePresentUpgradedConferenceCall: Self { .init("callsCore.presentUpgradedConferenceCall") }
}

public extension AppAction where Input == Void, Output == AccountGroupCallContextCacheImpl {
    static var callsCoreCachedGroupCallContexts: Self { .init("callsCore.cachedGroupCallContexts") }
}

public struct CallsCoreHooks {
    public let presentScreenCapturePicker: (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (String, Bool) -> Void) -> PlatformWindow?
    public let showCall: (PCallSession) -> Void
    public let removeCall: (PCallSession) -> Void
    public let accountContext: (AccountRecordId) -> (any AccountContextProtocol)?
    public let activeWindow: () -> PlatformWindow?
    public let devicesContext: (any SharedAccountContextProtocol) -> DevicesContext
    public let notice: (PlatformWindow, String, [String], @escaping (String?) -> Void) -> Void
    public let isCallVideoOptimized: () -> Bool
    public let makeVideoSource: (Signal<CallPicture, NoError>) -> AnyObject?
    public let streamPlayer: (any MediaPartsPlayer.Type)?

    public init(presentScreenCapturePicker: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (String, Bool) -> Void) -> PlatformWindow?,
                showCall: @escaping (PCallSession) -> Void,
                removeCall: @escaping (PCallSession) -> Void,
                accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?,
                activeWindow: @escaping () -> PlatformWindow?,
                devicesContext: @escaping (any SharedAccountContextProtocol) -> DevicesContext,
                notice: @escaping (PlatformWindow, String, [String], @escaping (String?) -> Void) -> Void,
                isCallVideoOptimized: @escaping () -> Bool = { true },
                makeVideoSource: @escaping (Signal<CallPicture, NoError>) -> AnyObject? = { _ in nil },
                streamPlayer: (any MediaPartsPlayer.Type)? = nil) {
        self.presentScreenCapturePicker = presentScreenCapturePicker
        self.showCall = showCall
        self.removeCall = removeCall
        self.accountContext = accountContext
        self.activeWindow = activeWindow
        self.devicesContext = devicesContext
        self.notice = notice
        self.isCallVideoOptimized = isCallVideoOptimized
        self.makeVideoSource = makeVideoSource
        self.streamPlayer = streamPlayer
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
