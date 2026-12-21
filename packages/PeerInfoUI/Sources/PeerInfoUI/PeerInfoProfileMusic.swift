import LoomCore
import TelegramCore
import TelegramContext
import Postbox
import SwiftSignalKit

public struct ProfileMusicTrack: Equatable {
    public let file: TelegramMediaFile
    public let playing: Bool

    public init(file: TelegramMediaFile, playing: Bool) {
        self.file = file
        self.playing = playing
    }
}

final class PeerInfoProfileMusic {
    private let playbackDisposable = MetaDisposable()
    private var playbackPeerId: PeerId?
    private weak var playbackContext: (any AccountContextProtocol)?
    private(set) var track: ProfileMusicTrack?
    var changed: (() -> Void)?

    deinit {
        playbackDisposable.dispose()
    }

    func bindPlayback(_ context: any AccountContextProtocol, peerId: PeerId) {
        guard playbackPeerId != peerId || playbackContext !== context else { return }
        playbackPeerId = peerId
        playbackContext = context
        track = nil
        playbackDisposable.set((PeerInfoUIHooks.shared.profileMusicTrack(context, peerId)
            |> deliverOnMainQueue
            |> distinctUntilChanged).start(next: { [weak self] track in
                guard let self else { return }
                self.track = track
                self.changed?()
            }))
    }

    func facts(_ file: TelegramMediaFile) -> Value {
        var title: String?
        var performer: String?
        for attribute in (track?.file ?? file).attributes {
            if case let .Audio(_, _, audioTitle, audioPerformer, _) = attribute {
                title = audioTitle
                performer = audioPerformer
                break
            }
        }
        return .record(["title": title.map(Value.string) ?? .null, "performer": performer.map(Value.string) ?? .null, "playing": .bool(track?.playing == true)])
    }
}
