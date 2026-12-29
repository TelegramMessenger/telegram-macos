import Strings
import TelegramCore

public struct GroupCallPanelData : ValueEquatable {
    public let peerId: EnginePeer.Id?
    public let info: GroupCallInfo?
    public let isChannel: Bool
    public let topParticipants: [GroupCallParticipantsContext.Participant]
    public let participantCount: Int
    public let activeSpeakers: Set<EnginePeer.Id>
    public private(set) weak var joinedCall: AnyObject?
    private let callPeerId: EnginePeer.Id?
    public var isJoined: Bool { joinedCall != nil }
    public var joinedPeerId: EnginePeer.Id? { isJoined ? callPeerId : nil }
    public init(
        peerId: EnginePeer.Id?,
        isChannel: Bool,
        info: GroupCallInfo?,
        topParticipants: [GroupCallParticipantsContext.Participant],
        participantCount: Int,
        activeSpeakers: Set<EnginePeer.Id>,
        joinedCall: AnyObject?,
        joinedPeerId: EnginePeer.Id?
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
