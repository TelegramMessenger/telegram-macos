import Strings
import Postbox
import TelegramCore

public protocol GroupCallHandle: AnyObject {
    func joinAsSpeakerIfNeeded(_ joinHash: String)
}

public struct GroupCallPanelData : ValueEquatable {
    public let peerId: PeerId?
    public let info: GroupCallInfo?
    public let isChannel: Bool
    public let topParticipants: [GroupCallParticipantsContext.Participant]
    public let participantCount: Int
    public let activeSpeakers: Set<PeerId>
    public private(set) weak var joinedCall: (any GroupCallHandle)?
    private let callPeerId: PeerId?
    public var isJoined: Bool { joinedCall != nil }
    public var joinedPeerId: PeerId? { isJoined ? callPeerId : nil }
    public init(
        peerId: PeerId?,
        isChannel: Bool,
        info: GroupCallInfo?,
        topParticipants: [GroupCallParticipantsContext.Participant],
        participantCount: Int,
        activeSpeakers: Set<PeerId>,
        joinedCall: (any GroupCallHandle)?,
        joinedPeerId: PeerId?
    ) {
        self.peerId = peerId
        self.info = info
        self.isChannel = isChannel
        self.topParticipants = topParticipants
        self.participantCount = participantCount
        self.activeSpeakers = activeSpeakers
        self.joinedCall = joinedCall
        callPeerId = joinedPeerId
    }
    
    public func isValueEqual(to rhs: GroupCallPanelData) -> Bool {
        self.peerId == rhs.peerId &&
            self.info == rhs.info &&
            self.topParticipants == rhs.topParticipants &&
            self.activeSpeakers == rhs.activeSpeakers &&
            self.isJoined == rhs.isJoined &&
            self.participantCount == rhs.participantCount &&
            self.isChannel == rhs.isChannel
    }
}
