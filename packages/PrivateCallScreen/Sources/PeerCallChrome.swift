import Foundation
import LoomUI
import LoomTelegram
import TelegramCore
import InputDataUI
import LoomCore

struct PeerCallSurfaceAppearance: Equatable {
    var metal: Bool
    var avatar: String
}

public struct PeerCallCaption: Equatable, LoomEncodableRecord {
    public let id: Int64
    public let speaker: UInt32
    public let name: String
    public let text: String

    public init(id: Int64, speaker: UInt32, name: String, text: String) {
        self.id = id
        self.speaker = speaker
        self.name = name
        self.text = text
    }
}

enum PeerCallCommand {
    case end, redial, accept, mute, screencast
}

private struct Contact: Encodable {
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

private struct Status: Encodable {
    let phase: String
    let canBeRemoved: Bool
    let account: Contact?
    var ringing: Bool?
    var startedAt, observedAt: Double?
    var reception: Int32?
    var emoji: String?
    var ended: PeerCallSessionEndedType?
    var failure: PeerCallSessionError?

    init(_ state: PeerCallState) {
        let external = state.externalState
        account = state.accountPeer.map(Contact.init)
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
            observedAt = CFAbsoluteTimeGetCurrent()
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

private struct CallFacts: LoomEncodableRecord {
    let width, height, backingScale: Double
    let peer: Contact?
    let callStatus: Status
    let participants: [Int64]
    let videos: [PeerCallVideoFrames.Frame]
    let remoteVideo: ExternalPeerCallState.RemoteVideoState
    let camera: String
    let cameraPermitted: Bool
    let callStateKnown, remoteBatteryLow, outgoingVideoPaused, isScreenCapture, isMuted, remoteMuted: Bool
    let isConference, supportsConferenceCalls, mouseInside, metal, animated: Bool
    let avatar: String

    init(_ state: PeerCallState, size: CGSize, animated: Bool, appearance: PeerCallSurfaceAppearance, videos: [PeerCallVideoFrames.Frame] = []) {
        let external = state.externalState
        width = size.width
        height = size.height
        backingScale = System.backingScale
        peer = state.peer.map(Contact.init)
        callStatus = Status(state)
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

final class PeerCallChrome {
    private var arguments: Arguments?
    weak var screen: LoomScreenController?
    private var captions: [PeerCallCaption] = []
    private var snapshot: Value?

    func bindings() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.library("peerCall")])
        libraries.bind.peerCall.mute { [weak self] _ in self?.arguments?.performAction(.mute) }
        libraries.bind.peerCall.screencast { [weak self] _ in self?.arguments?.performAction(.screencast) }
        libraries.bind.peerCall.accept { [weak self] _ in self?.arguments?.performAction(.accept) }
        libraries.bind.peerCall.redial { [weak self] _ in self?.arguments?.performAction(.redial) }
        libraries.bind.peerCall.end { [weak self] _ in self?.arguments?.performAction(.end) }
        libraries.bind.peerCall.camera { [weak self] on, _ in self?.arguments?.setCamera(on) }
        libraries.bind.peerCall.invite { [weak self] title, _ in self?.arguments?.addMembers(title) }
        libraries.bind.peerCall.settings { [weak self] _ in self?.arguments?.openSettings() }
        libraries.bind.peerCall.cameraSettings { [weak self] _ in self?.arguments?.openCameraSettings() }
        return libraries
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        guard captions != lines else { return }
        captions = lines
        screen?.set("captions", lines.loomValue)
    }

    func update(_ state: PeerCallState, arguments: Arguments, size: CGSize, animated: Bool, appearance: PeerCallSurfaceAppearance, videos: [PeerCallVideoFrames.Frame] = []) {
        self.arguments = arguments
        let next = CallFacts(state, size: size, animated: animated, appearance: appearance, videos: videos).loomValue
        guard snapshot != next else { return }
        snapshot = next
        screen?.handle("callChanged", [next])
    }
}
