import CallEngine
import Postbox
import TelegramCore

public typealias PresentationGroupCallRequestedVideo = GroupCallInstance.Channel

public extension GroupCallParticipantsContext.Participant {
    var videoEndpointId: String? {
        return self.videoDescription?.endpointId
    }

    var presentationEndpointId: String? {
        return self.presentationDescription?.endpointId
    }
}

extension GroupCallParticipantsContext.Participant {
    public func requestedVideoChannel(minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        requestedVideoChannel(videoDescription, minQuality: minQuality, maxQuality: maxQuality)
    }

    public func requestedPresentationVideoChannel(minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        requestedVideoChannel(presentationDescription, minQuality: minQuality, maxQuality: maxQuality)
    }

    private func requestedVideoChannel(_ description: VideoDescription?, minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        guard let ssrc, let description, let peer else { return nil }
        return PresentationGroupCallRequestedVideo(
            audioSsrc: ssrc,
            peerId: peer.id.id._internalGetInt64Value(),
            endpointId: description.endpointId,
            ssrcGroups: description.ssrcGroups.map { .init(semantics: $0.semantics, ssrcs: $0.ssrcs) },
            minQuality: minQuality,
            maxQuality: maxQuality
        )
    }
}

public struct PresentationGroupCallSummaryState: Equatable {
    public var info: GroupCallInfo?
    public var participantCount: Int
    public var callState: PresentationGroupCallState
    public var topParticipants: [GroupCallParticipantsContext.Participant]
    public var activeSpeakers: Set<PeerId>
}

public enum PresentationGroupCallMuteAction: Equatable {
    case muted(isPushToTalkActive: Bool)
    case unmuted
    
    public var isEffectivelyMuted: Bool {
       switch self {
           case let .muted(isPushToTalkActive):
               return !isPushToTalkActive
           case .unmuted:
               return false
       }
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
    
    public var myPeerId: PeerId
    public var networkState: NetworkState
    public var canManageCall: Bool
    public var adminIds: Set<PeerId>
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
    public var defaultSendAs: PeerId?
    public var sendPaidMessageStars: Int64?
    
    public var sendAs:[SendAsPeer]
    
    public var presentationEndpointId: String?
    
    public var sources: VideoSources = .init()
}
public struct PresentationGroupCallMembers: Equatable {
    public var participants: [GroupCallParticipantsContext.Participant]
    public var speakingParticipants: Set<PeerId>
    public var totalCount: Int
    public var loadMoreToken: String?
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

