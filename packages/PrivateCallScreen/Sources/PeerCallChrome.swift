import QuartzCore
import LoomAppKit
import Postbox
import TelegramCore
import InputDataUI
import LoomCore
import LoomUI

struct PeerCallSurfaceAppearance: Equatable {
    var metal: Bool
    var avatar: String
}

public struct PeerCallCaption: Equatable {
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

final class PeerCallChrome {
    let imageSource: LoomImageSource
    private var arguments: Arguments?
    private weak var screen: LoomScreenController?
    private var captions: [PeerCallCaption] = []
    private var snapshot: Value?

    init(avatars: (any PeerCallAvatarImages)?) {
        var images: [String: CGImage] = [:]
        for type in PeerCallActionType.all {
            let artwork = peerCallActionImages(type)
            let key = "peerCall:action:\(type.id):1"
            images["\(key):normal"] = artwork.normal
            if let active = artwork.active {
                images["\(key):active"] = active
                images["peerCall:actionMask:\(type.id):1"] = active
            }
        }
        for (name, resource) in [("settings", PeerCallImageResource.icSettings), ("invite", .icAddPeople), ("micro", .icMicrophoneoff)] {
            images["peerCall:\(name)"] = peerCallArtwork(resource.rawValue)
        }
        imageSource = LoomChainedImageSource(.prefix("peerCall:"), fallback: avatars, forwardsInlineMedia: false) { [images] name, _, _, _, update in
            update(images[name], false)
            return nil
        }
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.onPublish = { [weak self] value in
            guard case let .record(fields) = value, let arguments = self?.arguments else { return }
            if let id = fields["action"]?.asString, let action = PeerCallActionType.all.first(where: { $0.id == id }) {
                arguments.performAction(action)
            } else if case let .bool(on)? = fields["setCamera"] {
                arguments.setCamera(on)
            } else if let title = fields["invite"]?.asString {
                arguments.addMembers(title)
            } else if fields["settings"] == .bool(true) {
                arguments.openSettings()
            } else if fields["openCameraSettings"] == .bool(true) {
                arguments.openCameraSettings()
            }
        }
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        guard captions != lines else { return }
        captions = lines
        screen?.set("captions", .list(lines.map { line in
            .record(["id": .string(String(line.id)), "own": .bool(line.speaker == 0), "name": .string(line.name), "text": .string(line.text)])
        }))
    }

    func update(_ state: PeerCallState, arguments: Arguments, size: NSSize, animated: Bool, appearance: PeerCallSurfaceAppearance) {
        self.arguments = arguments
        let next = Value.record(Self.record(state, size: size, animated: animated, appearance: appearance))
        guard snapshot != next else { return }
        snapshot = next
        screen?.handle("callChanged", [next])
    }

    private static func record(_ state: PeerCallState, size: NSSize, animated: Bool, appearance: PeerCallSurfaceAppearance) -> LoomRecord {
        let external = state.externalState
        return [
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "backingScale": .double(Double(System.backingScale)),
            "peer": peerFacts(state.peer),
            "callStatus": callStatusFacts(state),
            "remoteBatteryLow": .bool(external.remoteBatteryLevel == .low),
            "participants": .list(external.participants.map { .string(String($0.id.toInt64())) }),
            "callStateKnown": .bool(state.hasExternalState),
            "videoAvailable": .bool(external.videoState != .notAvailable),
            "videoActive": .bool(external.videoState == .active(true)),
            "videoOff": .bool(external.videoState.isInactive),
            "cameraPermitted": .bool(external.videoState.isPermitted),
            "outgoingVideoPaused": .bool(external.isOutgoingVideoPaused),
            "isScreenCapture": .bool(external.isScreenCapture),
            "isMuted": .bool(external.isMuted),
            "remoteMuted": .bool(external.remoteAudioState == .muted),
            "isConference": .bool(state.externalState.conferenceReference != nil),
            "supportsConferenceCalls": .bool(state.externalState.supportsConferenceCalls),
            "mouseInside": .bool(state.mouseInside),
            "secretKey": .string(state.secretKey ?? ""),
            "metal": .bool(appearance.metal),
            "avatar": .string(appearance.avatar),
            "animated": .bool(animated),
        ]
    }

    private static func callStatusFacts(_ state: PeerCallState) -> Value {
        var facts: LoomRecord = [
            "canBeRemoved": .bool(state.externalState.canBeRemoved),
            "account": callAccountFacts(state.accountPeer),
        ]
        switch state.externalState.state {
        case .waiting:
            facts["phase"] = .string("waiting")
        case .connecting:
            facts["phase"] = .string("connecting")
        case .ringing:
            facts["phase"] = .string("ringing")
        case let .requesting(ringing):
            facts["phase"] = .string("requesting")
            facts["ringing"] = .bool(ringing)
        case let .active(startTime, reception, _):
            facts["phase"] = .string("active")
            facts["observedAt"] = .double(CFAbsoluteTimeGetCurrent())
            facts["startedAt"] = startTime.isFinite ? .double(startTime) : .null
            facts["reception"] = reception.map { .int(Int($0)) } ?? .null
        case let .reconnecting(startTime, reception, _):
            facts["phase"] = .string("reconnecting")
            facts["observedAt"] = .double(CFAbsoluteTimeGetCurrent())
            facts["startedAt"] = startTime.isFinite ? .double(startTime) : .null
            facts["reception"] = reception.map { .int(Int($0)) } ?? .null
        case let .terminating(reason):
            facts["phase"] = .string("terminating")
            facts["termination"] = callTerminationFact(reason)
            facts["error"] = callErrorFact(reason)
        case let .terminated(reason):
            facts["phase"] = .string("terminated")
            facts["termination"] = callTerminationFact(reason)
            facts["error"] = callErrorFact(reason)
        }
        return .record(facts)
    }

    private static func callTerminationFact(_ reason: PeerCallSessionTerminationReason?) -> Value {
        switch reason {
        case .ended(.busy): .string("busy")
        case .ended(.hungUp): .string("hungUp")
        case .ended(.missed): .string("missed")
        case .ended(.switchedToConference): .string("switchedToConference")
        case .error: .string("error")
        case nil: .null
        }
    }

    private static func callErrorFact(_ reason: PeerCallSessionTerminationReason?) -> Value {
        switch reason {
        case .error(.disconnected): .string("disconnected")
        case .error(.generic): .string("generic")
        case .error(.privacyRestricted): .string("privacyRestricted")
        case .error(.notSupportedByPeer): .string("notSupportedByPeer")
        case .error(.serverProvided): .string("serverProvided")
        case .ended, nil: .null
        }
    }

    private static func peerFacts(_ peer: EnginePeer?) -> Value {
        guard case let .user(user)? = peer else { return .record(["isUser": .bool(false)]) }
        return .record([
            "isUser": .bool(true),
            "firstName": user.firstName.map(Value.string) ?? .null,
            "lastName": user.lastName.map(Value.string) ?? .null,
        ])
    }

    private static func callAccountFacts(_ account: EnginePeer?) -> Value {
        guard let account else { return .null }
        var result: LoomRecord = ["address": account.addressName.map(Value.string) ?? .null]
        switch account {
        case let .user(user):
            result["isUser"] = .bool(true)
            result["firstName"] = user.firstName.map(Value.string) ?? .null
            result["lastName"] = user.lastName.map(Value.string) ?? .null
            result["hasPhone"] = .bool(user.phone != nil)
        case let .legacyGroup(group):
            result["title"] = .string(group.title)
        case let .channel(channel):
            result["title"] = .string(channel.title)
        case let .community(community):
            result["title"] = .string(community.title)
        case .secretChat:
            result["title"] = .string("")
        }
        return .record(result)
    }
}
