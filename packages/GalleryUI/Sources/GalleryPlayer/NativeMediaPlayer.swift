import Foundation
import InAppSettings
import MediaPlayerCore
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramMedia

func galleryBufferingStatus(postbox: Postbox, reference: FileMediaReference) -> Signal<(RangeSet<Int64>, Int64)?, NoError> {
    let size = reference.media.resource.size ?? 0
    return postbox.mediaBox.resourceRangesStatus(reference.media.resource)
        |> map { ranges -> (RangeSet<Int64>, Int64)? in (ranges, size) }
        |> deliverOnMainQueue
}

public protocol GalleryMediaBackend: AnyObject {
    var status: Signal<MediaPlayerStatus, NoError> { get }
    func play()
    func pause()
    func togglePlayPause()
    func seek(_ timestamp: Double)
    func seek(_ timestamp: Double, play: Bool)
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd)
    func setBaseRate(_ baseRate: Double)
    func setVolume(_ value: Float)
}

extension MediaPlayer: GalleryMediaBackend {
    public func seek(_ timestamp: Double) { seek(timestamp: timestamp) }
    public func seek(_ timestamp: Double, play: Bool) { seek(timestamp: timestamp, play: play) }
    public func setActionAtEnd(_ value: MediaPlayerActionAtEnd) { actionAtEnd = value }
}

extension ChunkMediaPlayerV2: GalleryMediaBackend {
    public func seek(_ timestamp: Double) { seek(timestamp: timestamp, play: nil) }
    public func seek(_ timestamp: Double, play: Bool) { seek(timestamp: timestamp, play: play) }
    public func setActionAtEnd(_ value: MediaPlayerActionAtEnd) { actionAtEnd = value.chunkAction }
    public func setVolume(_ value: Float) { setVolume(volume: value) }
}

final class NativeMediaPlayer: UniversalVideoContentView {
    var duration: Double { reference.media.duration ?? 0 }
    var isChunked: Bool { backend is ChunkMediaPlayerV2 }

    let view: MediaPlayerView
    private let backend: GalleryMediaBackend
    private let postbox: Postbox
    private let reference: FileMediaReference

    convenience init(postbox: Postbox, reference: FileMediaReference, chunked: Bool = false, fetchAutomatically: Bool = false, preventsCapture: Bool = false) {
        let view = MediaPlayerView()
        view.preventsCapture = preventsCapture
        let backend: GalleryMediaBackend
        if chunked {
            backend = ChunkMediaPlayerV2(
                params: ChunkMediaPlayerV2.MediaDataReaderParams(appliesContentFilter: false),
                source: .directFetch(ChunkMediaPlayerV2.SourceDescription.ResourceDescription(
                    postbox: postbox,
                    size: reference.media.size ?? 0,
                    reference: reference.resourceReference(reference.media.resource),
                    userLocation: reference.userLocation,
                    userContentType: reference.userContentType,
                    fetchAutomatically: fetchAutomatically
                )),
                video: true,
                enableSound: true,
                baseRate: FastSettings.playingVideoRate,
                volume: FastSettings.volumeRate,
                playerSurface: view.surface
            )
        } else {
            let player = MediaPlayer(postbox: postbox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), streamable: reference.media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, fetchAutomatically: fetchAutomatically, appliesContentFilter: false)
            player.attachPlayerView(view)
            backend = player
        }
        self.init(postbox: postbox, reference: reference, view: view, backend: backend)
    }

    init(postbox: Postbox, reference: FileMediaReference, view: MediaPlayerView = MediaPlayerView(), backend: GalleryMediaBackend) {
        self.postbox = postbox
        self.reference = reference
        self.view = view
        self.backend = backend
    }

    var status: Signal<MediaPlayerStatus, NoError> { backend.status }
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { galleryBufferingStatus(postbox: postbox, reference: reference) }
    func play() { backend.play() }
    func pause() { backend.pause() }
    func togglePlayPause() { backend.togglePlayPause() }
    func seek(_ timestamp: Double) { backend.seek(timestamp) }
    func seek(_ timestamp: Double, play: Bool) { backend.seek(timestamp, play: play) }
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) { backend.setActionAtEnd(value) }
    func setBaseRate(_ baseRate: Double) { backend.setBaseRate(baseRate) }
    func setVolume(_ value: Float) { backend.setVolume(value) }
}
