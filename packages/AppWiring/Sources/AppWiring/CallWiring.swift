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
                                              applyGroupCallResult: { shared, call in
        if let call = call as? GroupCallContext { applyGroupCallResult(shared, call) }
    }, isPasscodeLocked: { shared()?.lock.state.isPasscodeLocked ?? false }))
    AppActions.register(.callsRequestOrJoinConferenceCall) { context, input in
        requestOrJoinConferenceCall(context: context, initialInfo: input.0, reference: input.1) |> map { result in
            switch result {
            case let .success(callContext): return .success(callContext)
            case .fail: return .fail
            case let .samePeer(callContext): return .samePeer(callContext)
            }
        }
    }
    AppActions.register(.callsCorePresentUpgradedConferenceCall) { accountContext, input in
        guard let sharedContext = input.0 as? AppShared, let window = input.2 as? CallWindow else { return }
        let callContext = GroupCallContext(call: input.1, peerMemberContextsManager: accountContext.peerChannelMemberCategoriesContextsManager, window: window)
        sharedContext.dropCrossCall()
        sharedContext.peerCall?.contextObject = nil
        sharedContext.peerCall?.onCompletion?()
        applyGroupCallResult(input.0, callContext)
    }
    AppActions.register(.chatInterfaceMakeGroupCallPanelData) { context, input in
        guard let sharedContext = context.sharedContext as? AppShared else { return .single(nil) }
        let (peerId, isChannel, data) = input
        return sharedContext.groupCallContext |> take(1) |> mapToSignalPromotingError { groupCallContext in
            .single(GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: data.info, topParticipants: data.topParticipants, participantCount: data.info.participantCount, activeSpeakers: [], groupCall: groupCallContext))
        }
    }
    CallsLoomScreens.register()
}

public extension [CallSessionManagerImplementationVersion] {
    static var supported: Self {
        OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { CallSessionManagerImplementationVersion(version: $0.version, supportsVideo: $0.supportsVideo) }
    }
}
