import Foundation
import LoomCore
import PrivateCallScreen
import TelegramCallsCore
import TelegramCore

private func mapTerminationReason(_ reason: CallSessionTerminationReason?) -> PeerCallSessionTerminationReason? {
    guard let reason else { return nil }
    switch reason {
    case .ended(.hungUp): return .ended(.hungUp)
    case .ended(.busy): return .ended(.busy)
    case .ended(.missed): return .ended(.missed)
    case .ended(.switchedToConference): return .ended(.switchedToConference)
    case .error(.generic): return .error(.generic)
    case .error(.privacyRestricted): return .error(.privacyRestricted)
    case let .error(.notSupportedByPeer(isVideo)): return .error(.notSupportedByPeer(isVideo: isVideo))
    case let .error(.serverProvided(text)): return .error(.serverProvided(text: text))
    case .error(.disconnected): return .error(.disconnected)
    }
}

func mapCallState(_ state: CallState, canBeRemoved: Bool, supportsConference: Bool) -> ExternalPeerCallState {
    let externalState: ExternalPeerCallState.State = switch state.state {
    case .waiting: .waiting
    case .ringing: .ringing
    case let .requesting(ringing): .requesting(ringing: ringing)
    case .connecting: .connecting
    case let .active(startTime, reception, data): .active(startTime: startTime, reception: reception, emoji: callKeyEmoji(data).joined())
    case let .reconnecting(startTime, reception, data): .reconnecting(startTime: startTime, reception: reception, emoji: callKeyEmoji(data).joined())
    case let .terminating(reason): .terminating(mapTerminationReason(reason))
    case let .terminated(_, reason, _): .terminated(mapTerminationReason(reason))
    }
    let videoState: ExternalPeerCallState.VideoState = switch state.videoState {
    case .notAvailable: .notAvailable
    case let .inactive(available): .inactive(available)
    case let .active(available): .active(available)
    case let .paused(available): .paused(available)
    }
    let remoteVideoState: ExternalPeerCallState.RemoteVideoState = switch state.remoteVideoState {
    case .active: .active
    case .inactive: .inactive
    case .paused: .paused
    }
    return .init(
        state: externalState, videoState: videoState, remoteVideoState: remoteVideoState,
        isMuted: state.isMuted, isOutgoingVideoPaused: state.isOutgoingVideoPaused, remoteAspectRatio: state.remoteAspectRatio,
        remoteAudioState: state.remoteAudioState == .active ? .active : .muted, remoteBatteryLevel: state.remoteBatteryLevel == .normal ? .normal : .low,
        isScreenCapture: state.isScreenCapture, canBeRemoved: canBeRemoved,
        participants: state.participants, conferenceReference: state.conferenceReference,
        supportsConferenceCalls: state.supportsConferenceCalls && supportsConference
    )
}

func callBarFacts(_ state: CallState, title: String?, accountName: String?, accountUsername: String?, accountCount: Int) -> LoomRecord {
    var facts: LoomRecord = [
        "chatTitle": title.map(Value.string) ?? .null,
        "accountCount": .int(accountCount),
        "accountUsername": accountUsername.map(Value.string) ?? .null,
        "accountName": accountName.map(Value.string) ?? .null,
        "muted": .bool(state.isMuted),
    ]
    switch state.state {
    case .waiting: facts["phase"] = "waiting"
    case .ringing: facts["phase"] = "ringing"
    case let .requesting(reached): (facts["phase"], facts["reached"]) = ("requesting", .bool(reached))
    case .connecting: facts["phase"] = "connecting"
    case let .active(start, _, _): (facts["phase"], facts["start"]) = ("active", .double(start + Date.timeIntervalBetween1970AndReferenceDate))
    case .reconnecting: facts["phase"] = "reconnecting"
    case .terminating: facts["phase"] = "terminating"
    case let .terminated(_, reason, _):
        facts["phase"] = "terminated"
        facts["canRecall"] = .bool(reason?.recall == true)
        if case .ended(.busy)? = reason { facts["reason"] = "busy" }
        if case .error? = reason { facts["reason"] = "error" }
    }
    return facts
}

func callErrorFacts(_ error: CallSessionError) -> (kind: Value, message: Value) {
    switch error {
    case .privacyRestricted: ("privacyRestricted", .null)
    case .notSupportedByPeer: ("notSupportedByPeer", .null)
    case let .serverProvided(text): ("serverProvided", .string(text))
    case .generic: ("generic", .null)
    case .disconnected: ("disconnected", .null)
    }
}
