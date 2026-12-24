import MediaPlayerCore
import Foundation
import LoomCore
import Strings
import TelegramVoip
import Postbox
import TelegramCore
import TgVoipWebrtc
import SwiftSignalKit
import TelegramContext

public typealias PresentationGroupCallRequestedVideo = OngoingGroupCallContext.VideoChannel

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

public final class PresentationCallVideoView {
    public enum Orientation {
        case rotation0
        case rotation90
        case rotation180
        case rotation270
    }
    
    public let holder: AnyObject
    public let view: LoomHost
    public let setVideoContentMode: (VideoGravity) -> Void
    public let setOnIsMirroredUpdated: (((Bool) -> Void)?) -> Void
    public let setIsPaused: (Bool) -> Void
    public let renderToSize: (NSSize, Bool) -> Void

    public init(
        holder: AnyObject,
        view: LoomHost,
        setOnFirstFrameReceived _: @escaping (((Float) -> Void)?) -> Void,
        getOrientation _: @escaping () -> Orientation,
        getAspect _: @escaping () -> CGFloat,
        setVideoContentMode: @escaping (VideoGravity) -> Void,
        setOnOrientationUpdated _: @escaping (((Orientation, CGFloat) -> Void)?) -> Void,
        setOnIsMirroredUpdated: @escaping (((Bool) -> Void)?) -> Void,
        setIsPaused: @escaping(Bool)->Void,
        renderToSize: @escaping(NSSize, Bool) -> Void
    ) {
        self.holder = holder
        self.view = view
        self.setOnIsMirroredUpdated = setOnIsMirroredUpdated
        self.setVideoContentMode = setVideoContentMode
        self.setIsPaused = setIsPaused
        self.renderToSize = renderToSize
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

public struct VideoSources : ValueEquatable {
    public func isValueEqual(to rhs: VideoSources) -> Bool {
        Self.sourcesEqual(video, rhs.video) && Self.sourcesEqual(screencast, rhs.screencast) && failed == rhs.failed
    }

    private static func sourcesEqual(_ lhs: VideoSourceMac?, _ rhs: VideoSourceMac?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.isEqual(rhs)
    }

    public var video: VideoSourceMac? = nil
    public var screencast: VideoSourceMac? = nil
    
    public var failed: Bool = false
    
    public var isEmpty: Bool {
        return video == nil && screencast == nil
    }
    public init(video: VideoSourceMac? = nil, screencast: VideoSourceMac? = nil, failed: Bool = false) {
        self.video = video
        self.screencast = screencast
        self.failed = failed
    }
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

public protocol PresentationGroupCall : AnyObject {
    

    
    var account: Account { get }
    var engine: TelegramEngine { get }
    var accountContext: (any AccountContextProtocol) { get }
    var sharedContext: (any SharedAccountContextProtocol) { get }
    var internalId: CallSessionInternalId { get }
    var peerId: PeerId? { get }
    var peer: Peer? { get }
    var joinAsPeerIdValue:Signal<PeerId, NoError> { get }
    var canBeRemoved: Signal<Bool, NoError> { get }
    var state: Signal<PresentationGroupCallState, NoError> { get }
    var members: Signal<PresentationGroupCallMembers?, NoError> { get }
    var audioLevels: Signal<[(PeerId, UInt32, Float, Bool)], NoError> { get }
    var myAudioLevel: Signal<Float, NoError> { get }
    var invitedPeers: Signal<[PresentationGroupCallInvitedPeer], NoError> { get }
    var invitationErrors: Signal<InviteConferenceCallParticipantError, NoError> { get }
    var isMuted: Signal<Bool, NoError> { get }
    var summaryState: Signal<PresentationGroupCallSummaryState?, NoError> { get }
    var callInfo: Signal<GroupCallInfo?, NoError> { get }
    var stateVersion: Signal<Int, NoError> { get }
        
    var callId: Int64? { get }
    
    var isStream: Bool { get }
    var isConference: Bool { get }

    var e2eEncryptionKeyHash: Signal<Data?, NoError> { get }

    var mustStopSharing:(()->Void)? { get set }
    var mustStopVideo:(()->Void)? { get set }
    
    var messagesState: Signal<GroupCallMessagesContext.State, NoError> { get }

    var inviteLinks:Signal<GroupCallInviteLinks?, NoError> { get }

    var permissions:(PresentationGroupCallMuteAction, @escaping(Bool)->Void)->Void { get set }
    
    var displayAsPeers: Signal<[FoundPeer]?, NoError> { get }
    
    func raiseHand()
    func lowerHand()
    func resetListenerLink()

    func leave(terminateIfPossible: Bool) -> Signal<Bool, NoError>
    func toggleIsMuted()
    func setVolume(peerId: PeerId, volume: Int32, sync: Bool)
    func setIsMuted(action: PresentationGroupCallMuteAction)
    func setIncomingAudioHandler(_ handler: CallIncomingAudioHandler?)
    func updateMuteState(peerId: PeerId, isMuted: Bool) -> GroupCallParticipantsContext.Participant.MuteState?
    func invitePeer(_ peerId: PeerId, isVideo: Bool) -> Bool
    func kickPeer(id: EnginePeer.Id)
    func removedPeer(_ peerId: PeerId)
    func updateDefaultParticipantsAreMuted(isMuted: Bool)
    
    func setRequestedVideoList(items: [PresentationGroupCallRequestedVideo])
    func setSuspendVideoChannelRequests(_ value: Bool)
    func makeVideoView(endpointId: String, videoMode: GroupCallVideoMode, completion: @escaping (PresentationCallVideoView?) -> Void)
    func requestVideo(deviceId: String, source: VideoSourceMac)
    func disableVideo()
    func requestScreencast(deviceId: String, source: VideoSourceMac)
    func disableScreencast()
    
    func toggleVideoFailed(failed: Bool)

    func loadMore()

    func joinAsSpeakerIfNeeded(_ joinHash: String)
    func reconnect(as peerId: PeerId) -> Void
    func updateTitle(_ title: String, force: Bool) -> Void
    func setShouldBeRecording(_ shouldBeRecording: Bool, title: String?, videoOrientation: Bool?) -> Void
    func startScheduled()
    func toggleScheduledSubscription(_ subscribe: Bool)
    
    func sendMessage(text: String, entities: [MessageTextEntity], paidStars: Int64?)
    func sendStars(amount: Int64)
    func deleteMessage(id: GroupCallMessagesContext.Message.Id, authorId: EnginePeer.Id, reportSpam: Bool, deleteAll: Bool)
    func updateMessagesEnabled(isEnabled: Bool)
    func setDefaultSendAs(_ peerId: PeerId?)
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

