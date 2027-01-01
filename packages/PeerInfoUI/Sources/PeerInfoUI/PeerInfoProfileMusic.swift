import TelegramMedia
import LoomApp
import TelegramCore
import TelegramContext
import SwiftSignalKit

struct ProfileMusicTrack: Equatable {
    let file: TelegramMediaFile, playing: Bool
}

func profileMusicPlayer(_ controller: APController?, peerId: EnginePeer.Id, _ context: any AccountContextProtocol) -> APProfileSavedController? {
    guard let controller = controller as? APProfileSavedController, controller.peer.id == peerId, controller.account.id == context.account.id else { return nil }
    return controller
}

func profileMusicPlayers(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id) -> Signal<APProfileSavedController?, NoError> {
    (APController.shared(context)?.inlineAudioController ?? .single(nil)) |> deliverOnMainQueue |> map { [weak context] controller in context.flatMap { profileMusicPlayer(controller, peerId: peerId, $0) } }
}

private func profileMusicTrack(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id) -> Signal<ProfileMusicTrack?, NoError> {
    profileMusicPlayers(context, peerId) |> mapToSignal { controller -> Signal<ProfileMusicTrack?, NoError> in
        guard let controller else { return .single(nil) }
        return controller.playbackPlayer |> deliverOnMainQueue |> mapToSignal { [weak controller] player -> Signal<ProfileMusicTrack?, NoError> in
            guard let player, case let .savedMusic(reference, _)? = controller?.currentSong?.entry else { return .single(nil) }
            return player.status |> map { ProfileMusicTrack(file: reference.media, playing: $0.status == .playing && $0.generationTimestamp > 0) }
        }
    }
}

final class PeerInfoProfileMusic {
    private let playbackDisposable = MetaDisposable()
    private var playbackPeerId: EnginePeer.Id?
    private weak var playbackContext: (any AccountContextProtocol)?
    private(set) var track: ProfileMusicTrack?
    var changed: (() -> Void)?

    deinit {
        playbackDisposable.dispose()
    }

    func bindPlayback(_ context: any AccountContextProtocol, peerId: EnginePeer.Id) {
        guard playbackPeerId != peerId || playbackContext !== context else { return }
        playbackPeerId = peerId
        playbackContext = context
        track = nil
        playbackDisposable.set((profileMusicTrack(context, peerId)
            |> deliverOnMainQueue
            |> distinctUntilChanged).start(next: { [weak self] track in
                guard let self else { return }
                self.track = track
                self.changed?()
            }))
    }

    func facts(_ file: TelegramMediaFile) -> Value {
        for case let .Audio(_, _, title, performer, _) in (track?.file ?? file).attributes {
            return ["title": .optionalString(title), "performer": .optionalString(performer), "playing": .bool(track?.playing == true)]
        }
        return ["title": .null, "performer": .null, "playing": .bool(track?.playing == true)]
    }
}
