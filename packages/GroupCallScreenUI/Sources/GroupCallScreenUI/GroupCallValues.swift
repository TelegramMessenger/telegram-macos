import LoomCore
import Postbox
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TgVoipWebrtc

public enum GroupCallUIController {
    public final class UIData {
        public let call: PresentationGroupCall
        public let peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager
        public init(call: PresentationGroupCall, peerMemberContextsManager: PeerChannelMemberCategoriesContextsManager) {
            self.call = call
            self.peerMemberContextsManager = peerMemberContextsManager
        }
    }
}

final class GroupCallsConfig {
    let videoLimit: Int
    init(_ config: AppConfiguration) {
        self.videoLimit = (config.data?["groupcall_video_participants_max"] as? Double).map(Int.init) ?? 30
    }
}

struct GroupCallVideoRequest: Equatable {
    let peerId: PeerId
    let endpointId: String
    let isScreencast, isLocal: Bool
    let minimum, maximum: PresentationGroupCallRequestedVideo.Quality
    let modes: [GroupCallActiveVideo.Mode]

    init?(_ value: Value) {
        guard case let .record(fields) = value, let id = fields["peerId"]?.asString.flatMap(Int64.init),
              let endpointId = fields["endpoint"]?.asString, let modes = fields["modes"]?.asList,
              let minimum = Self.quality(fields["minimum"]), let maximum = Self.quality(fields["maximum"]) else { return nil }
        peerId = PeerId(id)
        self.endpointId = endpointId
        isScreencast = fields["screencast"]?.isTruthy == true
        isLocal = fields["local"]?.isTruthy == true
        self.minimum = minimum
        self.maximum = maximum
        self.modes = modes.compactMap { $0.asString.flatMap(GroupCallActiveVideo.Mode.init) }
    }

    func channel(in participants: [GroupCallParticipantsContext.Participant]) -> PresentationGroupCallRequestedVideo? {
        guard !isLocal, let sender = participants.first(where: { $0.id == .peer(peerId) }) else { return nil }
        let channel = isScreencast ? sender.requestedPresentationVideoChannel(minQuality: minimum, maxQuality: maximum) : sender.requestedVideoChannel(minQuality: minimum, maxQuality: maximum)
        return channel?.endpointId == endpointId ? channel : nil
    }

    private static func quality(_ value: Value?) -> PresentationGroupCallRequestedVideo.Quality? {
        switch value?.asString {
        case "full": .full
        case "medium": .medium
        case "thumbnail": .thumbnail
        default: nil
        }
    }
}
