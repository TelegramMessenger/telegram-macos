import Strings
import Postbox
import TelegramCore

public protocol GroupCallContextProtocol: AnyObject {
    var call: PresentationGroupCall { get }
}

public struct GroupCallPanelData : ValueEquatable {
    public let peerId: PeerId?
    public let info: GroupCallInfo?
    public let isChannel: Bool
    public let topParticipants: [GroupCallParticipantsContext.Participant]
    public let participantCount: Int
    public let activeSpeakers: Set<PeerId>
    public private(set) weak var groupCall: (any GroupCallContextProtocol)?
    public init(
        peerId: PeerId?,
        isChannel: Bool,
        info: GroupCallInfo?,
        topParticipants: [GroupCallParticipantsContext.Participant],
        participantCount: Int,
        activeSpeakers: Set<PeerId>,
        groupCall: (any GroupCallContextProtocol)?
    ) {
        self.peerId = peerId
        self.info = info
        self.isChannel = isChannel
        self.topParticipants = topParticipants
        self.participantCount = participantCount
        self.activeSpeakers = activeSpeakers
        self.groupCall = groupCall
    }
    
    public func isValueEqual(to rhs: GroupCallPanelData) -> Bool {
        self.peerId == rhs.peerId &&
            self.info == rhs.info &&
            self.topParticipants == rhs.topParticipants &&
            self.activeSpeakers == rhs.activeSpeakers &&
            (self.groupCall != nil) == (rhs.groupCall != nil) &&
            self.participantCount == rhs.participantCount &&
            self.isChannel == rhs.isChannel
    }
}
