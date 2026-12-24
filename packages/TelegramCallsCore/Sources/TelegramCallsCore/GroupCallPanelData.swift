import Postbox
import TelegramContext
import TelegramCore

public protocol GroupCallContextProtocol: GroupCallHandle {
    var call: PresentationGroupCall { get }
}

public extension GroupCallContextProtocol {
    func joinAsSpeakerIfNeeded(_ joinHash: String) { call.joinAsSpeakerIfNeeded(joinHash) }
}

public extension GroupCallPanelData {
    var groupCall: (any GroupCallContextProtocol)? { joinedCall as? any GroupCallContextProtocol }

    init(peerId: PeerId?, isChannel: Bool, info: GroupCallInfo?, topParticipants: [GroupCallParticipantsContext.Participant],
         participantCount: Int, activeSpeakers: Set<PeerId>, groupCall: (any GroupCallContextProtocol)?) {
        self.init(peerId: peerId, isChannel: isChannel, info: info, topParticipants: topParticipants, participantCount: participantCount,
                  activeSpeakers: activeSpeakers, joinedCall: groupCall, joinedPeerId: groupCall?.call.peerId)
    }
}
