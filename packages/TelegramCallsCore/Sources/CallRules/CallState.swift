import Foundation
import Postbox
import TelegramCore

package enum CallTone {
    case undefined
    case ringback
    case busy
    case connecting
    case failed
    case ended
    case ringing

    package var sound: (name: String, type: String, repeats: Int)? {
        switch self {
        case .busy: ("voip_busy", "caf", 3)
        case .ringback: ("voip_ringback", "caf", -1)
        case .connecting: ("voip_connecting", "mp3", -1)
        case .failed: ("voip_fail", "caf", 1)
        case .ended: ("voip_end", "caf", 1)
        case .ringing: ("opening", "m4a", -1)
        case .undefined: nil
        }
    }
}

package func callTone(for state: CallState.State, isReconnecting: Bool, previous: CallSessionState?, hasCallContext: Bool, isOutgoing: Bool, isAcceptingIncomingConference: Bool = false) -> CallTone? {
    if isAcceptingIncomingConference {
        return nil
    }
    if isReconnecting {
        return .connecting
    }
    guard let previous = previous else {
        if hasCallContext {
            return nil
        }
        return isOutgoing ? .ringback : .ringing
    }
    switch previous {
    case .accepting, .active, .dropping, .requesting:
        switch state {
        case .connecting:
            if case .requesting = previous {
                return .ringback
            } else {
                return .connecting
            }
        case .requesting(true): return .ringback
        case let .terminated(_, reason, _):
            switch reason {
            case .ended(.busy): return .busy
            case .ended(.hungUp), .ended(.missed): return .ended
            case .error: return .failed
            default: return nil
            }
        case .ringing: return .ringing
        default: return nil
        }
    case .ringing:
        if case .ringing = state {
            return .ringing
        }
        return nil
    default: return nil
    }
}

public struct OngoingCallContextState: Equatable {
    public enum State {
        case initializing
        case connected
        case reconnecting
        case failed
    }

    public enum VideoState: Equatable {
        case notAvailable
        case inactive
        case active
        case paused
    }

    public enum RemoteVideoState: Equatable {
        case inactive
        case active
        case paused
    }

    public enum RemoteAudioState: Equatable {
        case active
        case muted
    }

    public enum RemoteBatteryLevel: Equatable {
        case normal
        case low
    }

    public var state: State
    public var videoState: VideoState
    public var remoteVideoState: RemoteVideoState
    public var remoteAudioState: RemoteAudioState
    public var remoteBatteryLevel: RemoteBatteryLevel
    public var remoteAspectRatio: Float
    public init(state: State, videoState: VideoState, remoteVideoState: RemoteVideoState, remoteAudioState: RemoteAudioState, remoteBatteryLevel: RemoteBatteryLevel, remoteAspectRatio: Float) {
        self.state = state
        self.videoState = videoState
        self.remoteVideoState = remoteVideoState
        self.remoteAudioState = remoteAudioState
        self.remoteBatteryLevel = remoteBatteryLevel
        self.remoteAspectRatio = remoteAspectRatio
    }
}

public struct CallState: Equatable {
    public enum State: Equatable {
        case waiting
        case ringing
        case requesting(Bool)
        case connecting(Data?)
        case active(Double, Int32?, Data)
        case reconnecting(Double, Int32?, Data)
        case terminating(CallSessionTerminationReason?)
        case terminated(CallId?, CallSessionTerminationReason?, Bool)
    }

    public enum VideoState: Equatable {
        case notAvailable
        case inactive(Bool)
        case active(Bool)
        case paused(Bool)
    }

    public typealias RemoteAudioState = OngoingCallContextState.RemoteAudioState
    public typealias RemoteBatteryLevel = OngoingCallContextState.RemoteBatteryLevel
    public typealias RemoteVideoState = OngoingCallContextState.RemoteVideoState

    public let state: State
    public let videoState: VideoState
    public let remoteVideoState: RemoteVideoState
    public let isMuted: Bool
    public let isOutgoingVideoPaused: Bool
    public let remoteAspectRatio: Float
    public let remoteAudioState: RemoteAudioState
    public let remoteBatteryLevel: RemoteBatteryLevel
    public let isScreenCapture: Bool
    public let participants: [EnginePeer]
    public let conferenceReference: MessageId?
    public let supportsConferenceCalls: Bool

    public init(state: State, videoState: VideoState, remoteVideoState: RemoteVideoState, isMuted: Bool, isOutgoingVideoPaused: Bool, remoteAspectRatio: Float, remoteAudioState: RemoteAudioState, remoteBatteryLevel: RemoteBatteryLevel, isScreenCapture: Bool, participants: [EnginePeer], conferenceReference: MessageId?, supportsConferenceCalls: Bool) {
        self.state = state
        self.videoState = videoState
        self.remoteVideoState = remoteVideoState
        self.isMuted = isMuted
        self.isOutgoingVideoPaused = isOutgoingVideoPaused
        self.remoteAspectRatio = remoteAspectRatio
        self.remoteAudioState = remoteAudioState
        self.remoteBatteryLevel = remoteBatteryLevel
        self.isScreenCapture = isScreenCapture
        self.participants = participants
        self.conferenceReference = conferenceReference
        self.supportsConferenceCalls = supportsConferenceCalls
    }
}

package struct CallStep {
    package enum Engine { case start, stop, keep }

    package let state: CallState.State?
    package let engine: Engine
    package let losesConnection: Bool
    package let isOver: Bool
    package let becomesRemovable: Bool

    package init(from previous: CallSessionState?, to next: CallSessionState, engine context: OngoingCallContextState.State?, reception: Int32?, startedAt: Double, hangUpRequested: Bool) {
        var wasActive = false, wasTerminated = false
        switch previous {
        case .active: wasActive = true
        case .terminated: wasTerminated = true
        default: break
        }
        var losesConnection = false, isOver = false, becomesRemovable = false
        var engine: Engine = wasActive ? .stop : .keep
        switch next {
        case .ringing: state = .ringing
        case .accepting: state = .connecting(nil)
        case let .requesting(ringing):
            state = .requesting(ringing)
            engine = .keep
        case .switchedToConference: state = nil
        case let .dropping(reason):
            state = .terminating(reason)
            isOver = true
        case let .terminated(id, reason, options):
            state = .terminated(id, reason, options.contains(.reportRating))
            isOver = true
            becomesRemovable = !wasTerminated && !terminationKeepsCallForRecall(reason, hangUpRequested: hangUpRequested)
        case let .active(_, _, key, _, _, _, _, _, _):
            engine = wasActive ? .keep : .start
            switch context {
            case .initializing, nil: state = .connecting(key)
            case .connected: state = .active(startedAt, reception, key)
            case .reconnecting: state = .reconnecting(startedAt, reception, key)
            case .failed:
                state = nil
                losesConnection = true
            }
        }
        (self.engine, self.losesConnection, self.isOver, self.becomesRemovable) = (engine, losesConnection, isOver, becomesRemovable)
    }
}
