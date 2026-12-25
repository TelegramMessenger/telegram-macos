import CallsUI
import CallVideoLayer
import Foundation
import GroupCallScreenUI
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramMedia

public func installCalls(shared: @escaping () -> AppShared?, accountContext: @escaping (AccountRecordId) -> (any AccountContextProtocol)?, activeWindow: @escaping () -> PlatformWindow?,
                         started: @escaping (PCallSession) -> Void = { _ in },
                         pickScreen: @escaping (DevicesContext, Bool, (any AccountContextProtocol)?, @escaping (String, Bool) -> Void) -> PlatformWindow? = { _, _, _, _ in nil },
                         makeVideoSource: @escaping (Signal<CallVideoPictures.Frame, NoError>) -> AnyObject? = { CallVideoPictures(frames: $0) }) {
    installCallsCoreHooks(CallsCoreHooks(presentScreenCapturePicker: pickScreen, showCall: {
        shared()?.showCall(with: $0)
        started($0)
    }, removeCall: { shared()?.removeCall($0) }, accountContext: accountContext, activeWindow: activeWindow, devicesContext: {
        guard let shared = $0 as? AppShared else { preconditionFailure("calls need AppShared") }
        return shared.devicesContext
    }, notice: { showCallNotice($1, $2, for: $0, onResult: $3) }, isCallVideoOptimized: { CallVideoTuning.isOptimized }, makeVideoSource: makeVideoSource, streamPlayer: LiveMediaPartsPlayer.self))
    PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { ($0 as? AppShared)?.getCrossAccountCallSession() }, getCrossAccountGroupCall: { ($0 as? AppShared)?.getCrossAccountGroupCall() },
                                              groupCallMinFullScreenSize: { GroupCallTheme.minFullScreenSize }, applyGroupCallResult: { shared, call in
        if let call = call as? GroupCallContext { applyGroupCallResult(shared, call) }
    }, isPasscodeLocked: { shared()?.lock.state.isPasscodeLocked ?? false }))
    CallsLoomScreens.register()
}

public extension [CallSessionManagerImplementationVersion] {
    static var supported: Self {
        OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { CallSessionManagerImplementationVersion(version: $0.version, supportsVideo: $0.supportsVideo) }
    }
}
