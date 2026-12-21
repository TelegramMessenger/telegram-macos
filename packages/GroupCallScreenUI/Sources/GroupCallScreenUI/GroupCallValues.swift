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
    typealias Quality = PresentationGroupCallRequestedVideo.Quality

    let minVideo, maxVideo, minPresentation, maxPresentation: Quality

    static func parse(_ value: Value) -> (PeerId, GroupCallVideoRequest)? {
        guard case let .record(fields) = value, let id = fields["id"]?.asString.flatMap(Int64.init),
              let minVideo = quality(fields["minVideo"]), let maxVideo = quality(fields["maxVideo"]),
              let minPresentation = quality(fields["minPresentation"]), let maxPresentation = quality(fields["maxPresentation"]) else { return nil }
        return (PeerId(id), .init(minVideo: minVideo, maxVideo: maxVideo, minPresentation: minPresentation, maxPresentation: maxPresentation))
    }

    private static func quality(_ value: Value?) -> Quality? {
        switch value?.asString {
        case "full": .full
        case "medium": .medium
        case "thumbnail": .thumbnail
        default: nil
        }
    }
}
