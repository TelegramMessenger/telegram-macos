import TelegramCore

public extension GroupCallParticipantsContext.Participant {
    var videoEndpointId: String? { self.videoDescription?.endpointId }

    var presentationEndpointId: String? { self.presentationDescription?.endpointId }
}

public struct PresentationGroupCallSummaryState: Equatable {
    public var info: GroupCallInfo?
    public var participantCount: Int
    public var topParticipants: [GroupCallParticipantsContext.Participant]
    public var activeSpeakers: Set<EnginePeer.Id>

    package init(info: GroupCallInfo? = nil, participantCount: Int, topParticipants: [GroupCallParticipantsContext.Participant], activeSpeakers: Set<EnginePeer.Id>) {
        self.info = info
        self.participantCount = participantCount
        self.topParticipants = topParticipants
        self.activeSpeakers = activeSpeakers
    }
}

public struct VideoSources: Equatable {
    public var video: String?
    public var screencast: String?
    public var failed = false
}

public struct PresentationGroupCallState: Equatable {
    public enum NetworkState {
        case connecting
        case connected
    }
    
    public enum DefaultParticipantMuteState {
        case unmuted
        case muted
    }
    
    public var myPeerId: EnginePeer.Id
    public var networkState: NetworkState
    public var canManageCall: Bool
    public var adminIds: Set<EnginePeer.Id>
    public var muteState: GroupCallParticipantsContext.Participant.MuteState?
    public var defaultParticipantMuteState: DefaultParticipantMuteState?
    public var messagesEnabled: GroupCallParticipantsContext.State.MessagesAreEnabled?
    public var recordingStartTimestamp: Int32?
    public var title: String?
    public var raisedHand: Bool
    public var scheduleTimestamp: Int32?
    public var subscribedToScheduled: Bool
    public var isVideoEnabled: Bool
    public var isStream: Bool
    public var isChannel: Bool
    public var isConference: Bool
    public var defaultSendAs: EnginePeer.Id?
    public var sendPaidMessageStars: Int64?
    
    public var sendAs:[SendAsPeer]
    
    public var presentationEndpointId: String?
    
    public var sources: VideoSources = .init()

    public init(myPeerId: EnginePeer.Id, networkState: NetworkState = .connecting, canManageCall: Bool = false, adminIds: Set<EnginePeer.Id> = [], muteState: GroupCallParticipantsContext.Participant.MuteState?, defaultParticipantMuteState: DefaultParticipantMuteState? = nil,
                messagesEnabled: GroupCallParticipantsContext.State.MessagesAreEnabled?, recordingStartTimestamp: Int32? = nil, title: String?, raisedHand: Bool = false, scheduleTimestamp: Int32?, subscribedToScheduled: Bool,
                isVideoEnabled: Bool = false, isStream: Bool, isChannel: Bool, isConference: Bool, defaultSendAs: EnginePeer.Id? = nil, sendPaidMessageStars: Int64? = nil, sendAs: [SendAsPeer] = []) {
        self.myPeerId = myPeerId
        self.networkState = networkState
        self.canManageCall = canManageCall
        self.adminIds = adminIds
        self.muteState = muteState
        self.defaultParticipantMuteState = defaultParticipantMuteState
        self.messagesEnabled = messagesEnabled
        self.recordingStartTimestamp = recordingStartTimestamp
        self.title = title
        self.raisedHand = raisedHand
        self.scheduleTimestamp = scheduleTimestamp
        self.subscribedToScheduled = subscribedToScheduled
        self.isVideoEnabled = isVideoEnabled
        self.isStream = isStream
        self.isChannel = isChannel
        self.isConference = isConference
        self.defaultSendAs = defaultSendAs
        self.sendPaidMessageStars = sendPaidMessageStars
        self.sendAs = sendAs
    }
}

public struct PresentationGroupCallMembers: Equatable {
    public var participants: [GroupCallParticipantsContext.Participant]
    public var speakingParticipants: Set<EnginePeer.Id>
    public var totalCount: Int
    public var loadMoreToken: String?

    public init(participants: [GroupCallParticipantsContext.Participant], speakingParticipants: Set<EnginePeer.Id>, totalCount: Int, loadMoreToken: String?) {
        self.participants = participants
        self.speakingParticipants = speakingParticipants
        self.totalCount = totalCount
        self.loadMoreToken = loadMoreToken
    }
}

public enum GroupCallVideoMode {
    case video
    case screencast
}

public struct PresentationGroupCallInvitedPeer: Equatable {
    public enum State {
        case requesting
        case ringing
        case connecting
    }
    
    public var id: EnginePeer.Id
    public var state: State?
    
    public init(id: EnginePeer.Id, state: State?) {
        self.id = id
        self.state = state
    }
}
