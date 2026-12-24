import CallEngine
import TelegramCore

public typealias PresentationGroupCallRequestedVideo = GroupCallInstance.Channel

extension GroupCallParticipantsContext.Participant {
    public func requestedVideoChannel(minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        requestedVideoChannel(videoDescription, minQuality: minQuality, maxQuality: maxQuality)
    }

    public func requestedPresentationVideoChannel(minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        requestedVideoChannel(presentationDescription, minQuality: minQuality, maxQuality: maxQuality)
    }

    private func requestedVideoChannel(_ description: VideoDescription?, minQuality: PresentationGroupCallRequestedVideo.Quality, maxQuality: PresentationGroupCallRequestedVideo.Quality) -> PresentationGroupCallRequestedVideo? {
        guard let ssrc, let description, let peer else { return nil }
        return PresentationGroupCallRequestedVideo(
            audioSsrc: ssrc,
            peerId: peer.id.id._internalGetInt64Value(),
            endpointId: description.endpointId,
            ssrcGroups: description.ssrcGroups.map { .init(semantics: $0.semantics, ssrcs: $0.ssrcs) },
            minQuality: minQuality,
            maxQuality: maxQuality
        )
    }
}
