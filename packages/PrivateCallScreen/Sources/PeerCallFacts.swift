import Foundation
import LoomTelegram
import TelegramCore

struct PeerCallSurfaceAppearance: Equatable {
    var metal: Bool
    var avatar: String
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
    var ended: PeerCallSessionEndedType?
    var failure: PeerCallSessionError?

    init(_ state: PeerCallState) {
        let external = state.externalState
        account = state.accountPeer.map(CallContact.init)
        canBeRemoved = external.canBeRemoved
        switch external.state {
        case .waiting: phase = "waiting"
        case .ringing: phase = "ringing"
        case .connecting: phase = "connecting"
        case let .requesting(value):
            phase = "requesting"
            ringing = value
        case let .active(start, bars, key), let .reconnecting(start, bars, key):
            if case .active = external.state { phase = "active" } else { phase = "reconnecting" }
            startedAt = start.isFinite ? start : nil
            observedAt = Date().timeIntervalSinceReferenceDate
            reception = bars
            emoji = key
        case let .terminating(reason), let .terminated(reason):
            if case .terminating = external.state { phase = "terminating" } else { phase = "terminated" }
            switch reason {
            case let .ended(value): ended = value
            case let .error(value): failure = value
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
    let remoteVideo: ExternalPeerCallState.RemoteVideoState
    let camera: String
    let cameraPermitted: Bool
    let callStateKnown, remoteBatteryLow, outgoingVideoPaused, isScreenCapture, isMuted, remoteMuted: Bool
    let isConference, supportsConferenceCalls, mouseInside, metal, animated: Bool
    let avatar: String

    init(_ state: PeerCallState, size: CGSize, scale: Double, animated: Bool, appearance: PeerCallSurfaceAppearance, videos: [CallVideoRecord] = []) {
        let external = state.externalState
        width = size.width
        height = size.height
        backingScale = scale
        peer = state.peer.map(CallContact.init)
        callStatus = CallStatus(state)
        participants = external.participants.map { $0.id.toInt64() }
        remoteVideo = external.remoteVideoState
        switch external.videoState {
        case .notAvailable: (camera, cameraPermitted) = ("unavailable", false)
        case let .active(allowed): (camera, cameraPermitted) = ("active", allowed)
        case let .paused(allowed): (camera, cameraPermitted) = ("paused", allowed)
        case let .inactive(allowed): (camera, cameraPermitted) = ("inactive", allowed)
        }
        callStateKnown = state.hasExternalState
        remoteBatteryLow = external.remoteBatteryLevel == .low
        outgoingVideoPaused = external.isOutgoingVideoPaused
        isScreenCapture = external.isScreenCapture
        isMuted = external.isMuted
        remoteMuted = external.remoteAudioState == .muted
        isConference = external.conferenceReference != nil
        supportsConferenceCalls = external.supportsConferenceCalls
        mouseInside = state.mouseInside
        metal = appearance.metal
        avatar = appearance.avatar
        self.animated = animated
        self.videos = videos
    }
}
