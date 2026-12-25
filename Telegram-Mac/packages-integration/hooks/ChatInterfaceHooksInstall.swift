import LoomUI
import SwiftSignalKit
import ChatUI
import TelegramContext
import TelegramMedia
import AuthUI
import FeatureScreensUI
import TelegramCallsCore
import InputDataUI

extension ChatInteraction {
    var context: AccountContext {
        return self.interactionContext as! AccountContext
    }
}

func installChatInterfaceUIHooks() {
    registerForAccount(.chatInterfaceMakeGroupCallPanelData, whenUnavailable: .single(nil)) { context, input in
        let (peerId, isChannel, data) = input
        return context.sharedContext.groupCallContext |> take(1) |> mapToSignalPromotingError { groupCallContext in
            return .single(GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: data.info, topParticipants: data.topParticipants, participantCount: data.info.participantCount, activeSpeakers: [], groupCall: groupCallContext))
        }
    }
}
