import CallsUI
import ChatListUI
import CallVideoLayer
import ChatCore
import Foundation
import InputDataUI
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramMedia

func connectGroupCalls() {
    CallsUIHooks.forceUpdateStatusBarIconByDockTile = forceUpdateStatusBarIconByDockTile
    CallsUIHooks.selectGroupCallJoiner = { context, peerId, completion, canBeScheduled in
        selectGroupCallJoiner(context: context, peerId: peerId, completion: completion, canBeScheduled: canBeScheduled, waiting: ambientInlineWait(context.window, bound: true))
    }
}

public func installCalls() {
    CallsCoreHooks.shared.presentScreenCapturePicker = presentDesktopCapturerWindow
    CallsCoreHooks.shared.makeVideoSource = { CallVideoPictures(frames: $0) }
    CallsCoreHooks.shared.notice = { showCallNotice($1, $2, for: $0, onResult: $3) }
    CallsCoreHooks.shared.streamPlayer = LiveMediaPartsPlayer.self
    AppActions.register(.callsCorePresentUpgradedConferenceCall) { context, input in
        guard let shared = input.0 as? AppShared, let window = input.2 as? CallWindow else { return }
        let call = GroupCallContext(call: input.1, window: window)
        shared.dropCrossCall()
        shared.peerCall?.detach()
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
        OngoingCallContext.versions(includeReference: true).map { CallSessionManagerImplementationVersion(version: $0.version, supportsVideo: $0.supportsVideo) }
    }
}
