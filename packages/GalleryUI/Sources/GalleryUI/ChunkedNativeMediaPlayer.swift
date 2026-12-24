import Foundation
import Postbox
import SwiftSignalKit
import TelegramMediaPlayer
import MediaPlayerCore
import TelegramMedia
import RangeSet
import TelegramCore
import InAppSettings

final class ChunkedNativeMediaPlayer: UniversalVideoContentView {
    var duration: Double {
        return reference.media.duration ?? 0
    }

    let view = MediaPlayerView()
    private let mediaPlayer: ChunkMediaPlayerV2
    private let postbox: Postbox
    private let reference: FileMediaReference

    init(postbox: Postbox, reference: FileMediaReference, fetchAutomatically: Bool = false, preventsCapture: Bool = false) {
        self.postbox = postbox
        self.reference = reference
        view.preventsCapture = preventsCapture
        self.mediaPlayer = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(useV2Reader: true, appliesContentFilter: false),
            source: .directFetch(ChunkMediaPlayerV2.SourceDescription.ResourceDescription(
                postbox: postbox,
                size: reference.media.size ?? 0,
                reference: reference.resourceReference(reference.media.resource),
                userLocation: reference.userLocation,
                userContentType: reference.userContentType,
                statsCategory: statsCategoryForFileWithAttributes(reference.media.attributes),
                fetchAutomatically: fetchAutomatically
            )),
            video: true,
            enableSound: true,
            baseRate: FastSettings.playingVideoRate,
            volume: FastSettings.volumeRate,
            playerNode: view
        )
    }

    var status: Signal<MediaPlayerStatus, NoError> {
        return mediaPlayer.status
    }

    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        galleryBufferingStatus(postbox: postbox, reference: reference)
    }

    func play() {
        mediaPlayer.play()
    }

    func pause() {
        mediaPlayer.pause()
    }

    func togglePlayPause() {
        mediaPlayer.togglePlayPause(faded: false)
    }

    func seek(_ timestamp: Double) {
        mediaPlayer.seek(timestamp: timestamp, play: nil)
    }

    func seek(_ timestamp: Double, play: Bool) {
        mediaPlayer.seek(timestamp: timestamp, play: play)
    }

    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        mediaPlayer.actionAtEnd = value.chunkAction
    }

    func setBaseRate(_ baseRate: Double) {
        self.mediaPlayer.setBaseRate(baseRate)
    }

    func setVolume(_ value: Float) {
        self.mediaPlayer.setVolume(volume: value)
    }
}
