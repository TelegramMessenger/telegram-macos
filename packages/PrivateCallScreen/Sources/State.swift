import TelegramCore
import Postbox
import CoreFoundation


public extension PeerCallSessionTerminationReason {
    var recall: Bool {
        switch self {
        case .ended(.busy), .error(.disconnected):
            return true
        default:
            return false
        }
    }
}


public enum PeerCallSessionError: Equatable {
    case generic
    case privacyRestricted
    case notSupportedByPeer(isVideo: Bool)
    case serverProvided(text: String)
    case disconnected
}

public enum PeerCallSessionEndedType : Equatable {
    case hungUp
    case busy
    case missed
    case switchedToConference
}

public enum PeerCallSessionTerminationReason: Equatable {
    case ended(PeerCallSessionEndedType)
    case error(PeerCallSessionError)
}

public struct ExternalPeerCallState: Equatable {
    public enum State: Equatable {
       case waiting
       case ringing
       case requesting(ringing: Bool)
       case connecting
       case active(startTime: Double, reception: Int32?, emoji: String)
       case reconnecting(startTime: Double, reception: Int32?, emoji: String)
       case terminating(PeerCallSessionTerminationReason?)
       case terminated(PeerCallSessionTerminationReason?)
   }
   
   
    public enum VideoState: Equatable {
       case notAvailable
       case inactive(Bool)
       case active(Bool)
       case paused(Bool)

        var isInactive: Bool {
            if case .inactive = self { return true }
            return false
        }

        var isPermitted: Bool {
            switch self {
            case .notAvailable: return false
            case let .inactive(value), let .active(value), let .paused(value): return value
            }
        }
   }
   
   
   public enum RemoteAudioState: Equatable {
       case active
       case muted
   }
   
   public enum RemoteBatteryLevel: Equatable {
       case normal
       case low
   }

   
    public enum RemoteVideoState: Equatable {
       case inactive
       case active
       case paused
   }
   
    public var state: State
    public var videoState: VideoState
    public var remoteVideoState: RemoteVideoState
    public var isMuted: Bool
    public var isOutgoingVideoPaused: Bool
    public var remoteAspectRatio: Float
    public var remoteAudioState: RemoteAudioState
    public var remoteBatteryLevel: RemoteBatteryLevel
    public var isScreenCapture: Bool
    public var canBeRemoved: Bool
    public var participants: [EnginePeer]
    public var conferenceReference: MessageId?
    public var supportsConferenceCalls: Bool
    
    public init(state: State, videoState: VideoState, remoteVideoState: RemoteVideoState, isMuted: Bool, isOutgoingVideoPaused: Bool, remoteAspectRatio: Float, remoteAudioState: RemoteAudioState, remoteBatteryLevel: RemoteBatteryLevel, isScreenCapture: Bool, canBeRemoved: Bool, participants: [EnginePeer], conferenceReference: MessageId?, supportsConferenceCalls: Bool) {
        self.state = state
        self.videoState = videoState
        self.remoteVideoState = remoteVideoState
        self.isMuted = isMuted
        self.isOutgoingVideoPaused = isOutgoingVideoPaused
        self.remoteAspectRatio = remoteAspectRatio
        self.remoteAudioState = remoteAudioState
        self.remoteBatteryLevel = remoteBatteryLevel
        self.isScreenCapture = isScreenCapture
        self.canBeRemoved = canBeRemoved
        self.participants = participants
        self.conferenceReference = conferenceReference
        self.supportsConferenceCalls = supportsConferenceCalls
    }
}


struct PeerCallState : Equatable {
    
    var peer: EnginePeer?
    var accountPeer: EnginePeer?
    
    var hasExternalState: Bool = false
    
    var mouseInside: Bool = true
    
    var externalState: ExternalPeerCallState = .init(state: .connecting, videoState: .notAvailable, remoteVideoState: .inactive, isMuted: false, isOutgoingVideoPaused: true, remoteAspectRatio: 1.0, remoteAudioState: .active, remoteBatteryLevel: .normal, isScreenCapture: false, canBeRemoved: false, participants: [], conferenceReference: nil, supportsConferenceCalls: true)
    
    var secretKey: String? {
        switch self.externalState.state {
        case .active(_, _, let emoji), .reconnecting(_, _, let emoji):
            return emoji
        default:
            return nil
        }
    }
}
