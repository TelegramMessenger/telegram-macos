import Foundation
import LoomTelegram
import TelegramCallsCore
import TelegramCore

struct PeerCallState: Equatable {
    var peer: EnginePeer?
    var accountPeer: EnginePeer?
    var call: CallState?
    var canBeRemoved = false
    var supportsConference = true
    var mouseInside = true
    var keyEmoji: String?

    mutating func apply(_ call: CallState, canBeRemoved: Bool, supportsConference: Bool) {
        self.call = call
        self.canBeRemoved = canBeRemoved
        self.supportsConference = supportsConference
        switch call.state {
        case let .active(_, _, data), let .reconnecting(_, _, data): keyEmoji = callKeyEmoji(data).joined()
        default: keyEmoji = nil
        }
    }

    var finished: Bool {
        if canBeRemoved { return true }
        switch call?.state {
        case .terminating, .terminated: return true
        default: return false
        }
    }
}

struct CallVideoRecord: Encodable {
    struct Resolution: Encodable {
        let width, height: CGFloat
    }
    let id, source: String
    let incoming, mirrored: Bool
    let turns: Int
    let resolution: Resolution
}

struct CallContact: Encodable {
    let id: Int64
    let address: String?
    var firstName, lastName, title: String?
    var hasPhone = false
    var isUser = false

    init(_ peer: EnginePeer) {
        id = peer.id.toInt64()
        address = peer.addressName
        switch peer {
        case let .user(user):
            isUser = true
            firstName = user.firstName
            lastName = user.lastName
            hasPhone = user.phone != nil
        case let .legacyGroup(group): title = group.title
        case let .channel(channel): title = channel.title
        case let .community(community): title = community.title
        case .secretChat: break
        }
    }
}

struct CallStatus: Encodable {
    let phase: String
    let canBeRemoved: Bool
    let account: CallContact?
    var ringing: Bool?
    var startedAt, observedAt: Double?
    var reception: Int32?
    var emoji: String?
    var ended: String?
    var failure: [String: [String: String]]?

    init(_ state: PeerCallState) {
        account = state.accountPeer.map(CallContact.init)
        canBeRemoved = state.canBeRemoved
        switch state.call?.state {
        case .waiting: phase = "waiting"
        case .ringing: phase = "ringing"
        case .connecting, nil: phase = "connecting"
        case let .requesting(value):
            phase = "requesting"
            ringing = value
        case let .active(start, bars, _), let .reconnecting(start, bars, _):
            if case .active? = state.call?.state { phase = "active" } else { phase = "reconnecting" }
            startedAt = start.isFinite ? start : nil
            observedAt = Date().timeIntervalSinceReferenceDate
            reception = bars
            emoji = state.keyEmoji ?? ""
        case let .terminating(reason), let .terminated(_, reason, _):
            if case .terminating? = state.call?.state { phase = "terminating" } else { phase = "terminated" }
            switch reason {
            case .ended(.hungUp): ended = "hungUp"
            case .ended(.busy): ended = "busy"
            case .ended(.missed): ended = "missed"
            case .ended(.switchedToConference): ended = "switchedToConference"
            case .error(.disconnected): failure = ["disconnected": [:]]
            case .error: failure = [:]
            case nil: break
            }
        }
    }
}

struct CallFacts: LoomEncodableRecord {
    let width, height, backingScale: Double
    let peer: CallContact?
    let callStatus: CallStatus
    let participants: [Int64]
    let videos: [CallVideoRecord]
    let remoteVideo: String
    let camera: String
    let cameraPermitted: Bool
    let callStateKnown, remoteBatteryLow, outgoingVideoPaused, isScreenCapture, isMuted, remoteMuted: Bool
    let isConference, supportsConferenceCalls, mouseInside, metal, animated: Bool
    let avatar: String

    init(_ state: PeerCallState, size: CGSize, scale: Double, animated: Bool, metal: Bool, avatar: String, videos: [CallVideoRecord] = []) {
        let call = state.call
        width = size.width
        height = size.height
        backingScale = scale
        peer = state.peer.map(CallContact.init)
        callStatus = CallStatus(state)
        participants = (call?.participants ?? []).map { $0.id.toInt64() }
        switch call?.remoteVideoState {
        case .active: remoteVideo = "active"
        case .paused: remoteVideo = "paused"
        case .inactive, nil: remoteVideo = "inactive"
        }
        switch call?.videoState {
        case .notAvailable, nil: (camera, cameraPermitted) = ("unavailable", false)
        case let .active(allowed): (camera, cameraPermitted) = ("active", allowed)
        case let .paused(allowed): (camera, cameraPermitted) = ("paused", allowed)
        case let .inactive(allowed): (camera, cameraPermitted) = ("inactive", allowed)
        }
        callStateKnown = call != nil
        remoteBatteryLow = call?.remoteBatteryLevel == .low
        outgoingVideoPaused = call?.isOutgoingVideoPaused ?? true
        isScreenCapture = call?.isScreenCapture ?? false
        isMuted = call?.isMuted ?? false
        remoteMuted = call?.remoteAudioState == .muted
        isConference = call?.conferenceReference != nil
        supportsConferenceCalls = (call?.supportsConferenceCalls ?? true) && state.supportsConference
        mouseInside = state.mouseInside
        self.metal = metal
        self.avatar = avatar
        self.animated = animated
        self.videos = videos
    }
}
