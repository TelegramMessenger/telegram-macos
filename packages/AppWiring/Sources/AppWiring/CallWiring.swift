import CallsUI
import CallVideoLayer
import ChatCore
import Foundation
import GroupCallScreenUI
import InputDataUI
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
    CallsCoreHooks.install(CallsCoreHooks(presentScreenCapturePicker: pickScreen, showCall: {
        shared()?.showCall(with: $0)
        started($0)
    }, removeCall: { shared()?.removeCall($0) }, accountContext: accountContext, activeWindow: activeWindow, devicesContext: {
        guard let shared = $0 as? AppShared else { preconditionFailure("calls need AppShared") }
        return shared.devicesContext
    }, notice: { showCallNotice($1, $2, for: $0, onResult: $3) }, makeVideoSource: makeVideoSource, streamPlayer: LiveMediaPartsPlayer.self))
    PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { ($0 as? AppShared)?.getCrossAccountCallSession() }, getCrossAccountGroupCall: { ($0 as? AppShared)?.getCrossAccountGroupCall() },
                                              joinConference: { requestOrJoinConferenceCall(context: $0, initialInfo: $1, reference: $2) |> map { $0 } }, isPasscodeLocked: { shared()?.lock.state.isPasscodeLocked ?? false }))
    AppActions.register(.callsCorePresentUpgradedConferenceCall) { context, input in
        guard let shared = input.0 as? AppShared, let window = input.2 as? CallWindow else { return }
        let call = GroupCallContext(call: input.1, peerMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, window: window)
        shared.dropCrossCall()
        shared.peerCall?.contextObject = nil
        shared.peerCall?.onCompletion?()
        applyGroupCallResult(call)
    }
    AppActions.register(.chatInterfaceMakeGroupCallPanelData) { context, input in
        let (peerId, isChannel, data) = input
        return .single(GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: data.info, topParticipants: data.topParticipants, participantCount: data.info.participantCount, activeSpeakers: [], groupCall: (context.sharedContext as? AppShared)?.getCrossAccountGroupCall()))
    }
    CallsLoomScreens.register()
}

public extension [CallSessionManagerImplementationVersion] {
    static var supported: Self {
        OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { CallSessionManagerImplementationVersion(version: $0.version, supportsVideo: $0.supportsVideo) }
    }
}
