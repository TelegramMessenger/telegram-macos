import TelegramContext
import TelegramMedia
import TelegramMediaResources
import Postbox
import SwiftSignalKit
import TelegramCore

extension MediaPlayer: ChatDrawnVideoAutoplayPlayer {
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        actionAtEnd = value
    }
}

final class ChatVideoChunkedAutoplayPlayer: ChatDrawnVideoAutoplayPlayer {
    private let player: ChunkMediaPlayerV2

    init(postbox: Postbox, fileReference: FileMediaReference, volume: Float, surface: MediaPlayerSurface) {
        player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true),
            source: .directFetch(ChunkMediaPlayerV2.SourceDescription.ResourceDescription(
                postbox: postbox,
                size: fileReference.media.size ?? 0,
                reference: fileReference.resourceReference(fileReference.media.resource),
                userLocation: fileReference.userLocation,
                userContentType: fileReference.userContentType,
                statsCategory: statsCategoryForFileWithAttributes(fileReference.media.attributes),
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
        switch value {
        case let .loop(f):
            player.actionAtEnd = .loop(f)
        case let .action(f):
            player.actionAtEnd = .action(f)
        case let .loopDisablingSound(f):
            player.actionAtEnd = .loopDisablingSound(f)
        case .stop:
            player.actionAtEnd = .stop
        }
    }
}

func chatMusicFetchStatus(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile) -> Signal<MediaResourceStatus, NoError> {
    guard let fetchManager = accountFetchManager(for: context), !(file.resource is LocalFileReferenceMediaResource) else {
        return .single(.Local)
    }
    return fetchManager.fetchStatus(category: .file, location: .chat(message.id.peerId), locationKey: .messageId(message.id), resource: file.resource,
                                    reportExternalFetches: false)
}
