import TelegramContext
import TelegramMedia
import TelegramMediaResources
import SwiftSignalKit
import TelegramCore

extension MediaPlayer: ChatDrawnVideoAutoplayPlayer {
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        actionAtEnd = value
    }
}

final class ChatVideoChunkedAutoplayPlayer: ChatDrawnVideoAutoplayPlayer {
    private let player: ChunkMediaPlayerV2

    init(account: Account, fileReference: FileMediaReference, volume: Float, surface: MediaPlayerSurface) {
        player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(),
            source: .directFetch(ChunkMediaPlayerV2.SourceDescription.ResourceDescription(
                account: account,
                size: fileReference.media.size ?? 0,
                reference: fileReference.resourceReference(fileReference.media.resource),
                userLocation: fileReference.userLocation,
                userContentType: fileReference.userContentType,
                fetchAutomatically: false
            )),
            video: true,
            enableSound: false,
            volume: volume,
            playerSurface: surface
        )
    }

    var status: Signal<MediaPlayerStatus, NoError> {
        player.status
    }

    func play() {
        player.play()
    }

    func pause() {
        player.pause()
    }

    func seek(timestamp: Double, play: Bool?) {
        player.seek(timestamp: timestamp, play: play)
    }

    func attachPlayerSurface(_ surface: MediaPlayerSurface) {
    }

    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        player.actionAtEnd = value
    }
}

func chatMusicFetchStatus(context: any AccountContextProtocol, message: EngineRawMessage, file: TelegramMediaFile) -> Signal<EngineMediaResourceStatus, NoError> {
    guard let fetchManager = accountFetchManager(for: context), !(file.resource is LocalFileReferenceMediaResource) else {
        return .single(.Local)
    }
    return fetchManager.fetchStatus(category: .file, location: .chat(message.id.peerId), locationKey: .messageId(message.id), resource: file.resource,
                                    reportExternalFetches: false)
}
