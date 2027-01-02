import Foundation
import TelegramCore
import TelegramRust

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

func callRule(_ operation: UInt8, _ input: [UInt8]) -> [UInt8] {
    let message = [operation] + input
    guard let answer = telegram_helper_rules(0, message, message.count).bytes else { preconditionFailure() }
    return answer
}

private func callReasonByte(_ reason: CallSessionTerminationReason?) -> UInt8 {
    switch reason {
    case .ended(.busy): 0
    case .ended(.hungUp): 1
    case .ended(.missed): 2
    case .ended(.switchedToConference): 3
    case .error(.disconnected): 4
    case .error: 5
    case nil: 6
    }
}

func callSessionBytes(_ state: CallSessionState?) -> [UInt8] {
    switch state {
    case nil: [0, 0, 0]
    case .ringing: [1, 0, 0]
    case .accepting: [2, 0, 0]
    case let .requesting(ringing): [ringing ? 4 : 3, 0, 0]
    case .active: [5, 0, 0]
    case let .dropping(reason): [6, callReasonByte(reason), 0]
    case let .terminated(_, reason, options): [7, callReasonByte(reason), options.contains(.reportRating) ? 1 : 0]
    case .switchedToConference: [8, 0, 0]
    }
}

package func callTone(for state: CallState.State, isReconnecting: Bool, previous: CallSessionState?, hasCallContext: Bool, isOutgoing: Bool, isAcceptingIncomingConference: Bool = false) -> CallTone? {
    let shown: [UInt8] = switch state {
    case .waiting: [1, 6]
    case .ringing: [2, 6]
    case let .requesting(ringing): [ringing ? 4 : 3, 6]
    case let .connecting(key): [key == nil ? 5 : 6, 6]
    case .active: [7, 6]
    case .reconnecting: [8, 6]
    case let .terminating(reason): [9, callReasonByte(reason)]
    case let .terminated(_, reason, _): [10, callReasonByte(reason)]
    }
    let answer = callRule(76, shown + [isReconnecting ? 1 : 0] + callSessionBytes(previous) + [hasCallContext, isOutgoing, isAcceptingIncomingConference].map { $0 ? 1 : 0 })
    let tones: [CallTone?] = [nil, .ringback, .busy, .connecting, .failed, .ended, .ringing]
    return tones[Int(answer[0])]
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
    public let conferenceReference: EngineMessage.Id?
    public let supportsConferenceCalls: Bool

    public init(state: State, videoState: VideoState, remoteVideoState: RemoteVideoState, isMuted: Bool, isOutgoingVideoPaused: Bool, remoteAspectRatio: Float, remoteAudioState: RemoteAudioState, remoteBatteryLevel: RemoteBatteryLevel, isScreenCapture: Bool, participants: [EnginePeer], conferenceReference: EngineMessage.Id?, supportsConferenceCalls: Bool) {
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
        let connection: UInt8 = switch context {
        case nil: 0
        case .initializing: 1
        case .connected: 2
        case .reconnecting: 3
        case .failed: 4
        }
        let answer = callRule(75, callSessionBytes(previous) + callSessionBytes(next) + [connection, hangUpRequested ? 1 : 0])
        let engines: [Engine] = [.keep, .start, .stop]
        (engine, losesConnection) = (engines[Int(answer[1])], answer[2] & 1 != 0)
        (isOver, becomesRemovable) = (answer[2] & 2 != 0, answer[2] & 4 != 0)
        state = switch (answer[0], next) {
        case (0, _): nil
        case (2, _): .ringing
        case (3, _): .requesting(false)
        case (4, _): .requesting(true)
        case (5, _): .connecting(nil)
        case let (6, .active(_, _, key, _, _, _, _, _, _)): .connecting(key)
        case let (7, .active(_, _, key, _, _, _, _, _, _)): .active(startedAt, reception, key)
        case let (8, .active(_, _, key, _, _, _, _, _, _)): .reconnecting(startedAt, reception, key)
        case let (9, .dropping(reason)): .terminating(reason)
        case let (10, .terminated(id, reason, options)): .terminated(id, reason, options.contains(.reportRating))
        default: preconditionFailure()
        }
    }
}
