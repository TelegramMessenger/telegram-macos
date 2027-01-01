import Foundation
import InAppSettings
import MediaPlayerCore
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramMedia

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

final class NativeMediaPlayer: UniversalVideoContentView {
    var duration: Double { reference.media.duration ?? 0 }
    let isChunked: Bool

    let view: MediaPlayerView
    private let backend: GalleryMediaBackend
    private let engine: TelegramEngine
    private let reference: FileMediaReference

    convenience init(account: Account, reference: FileMediaReference, chunked: Bool = false, fetchAutomatically: Bool = false, preventsCapture: Bool = false) {
        let view = MediaPlayerView()
        view.preventsCapture = preventsCapture
        let engine = TelegramEngine(account: account), media = reference.media
        let player = MediaPlayer(engine: engine, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(media.resource), streamable: chunked || media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: true, baseRate: DeviceSettings.playingVideoRate, volume: DeviceSettings.volumeRate, fetchAutomatically: fetchAutomatically, resourceSize: chunked ? media.size : nil, appliesContentFilter: chunked)
        player.attachPlayerView(view)
        self.init(engine: engine, reference: reference, view: view, backend: player, isChunked: chunked)
    }

    init(engine: TelegramEngine, reference: FileMediaReference, view: MediaPlayerView = MediaPlayerView(), backend: GalleryMediaBackend, isChunked: Bool = false) {
        self.engine = engine
        self.isChunked = isChunked
        self.reference = reference
        self.view = view
        self.backend = backend
    }

    var status: Signal<MediaPlayerStatus, NoError> { backend.status }
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        let size = reference.media.resource.size ?? 0
        return engine.resources.resourceRangesStatus(resource: EngineMediaResource(reference.media.resource))
            |> map { ranges -> (RangeSet<Int64>, Int64)? in (ranges, size) }
            |> deliverOnMainQueue
    }
    func play() { backend.play() }
    func pause() { backend.pause() }
    func togglePlayPause() { backend.togglePlayPause() }
    func seek(_ timestamp: Double) { backend.seek(timestamp) }
    func seek(_ timestamp: Double, play: Bool) { backend.seek(timestamp, play: play) }
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) { backend.setActionAtEnd(value) }
    func setBaseRate(_ baseRate: Double) { backend.setBaseRate(baseRate) }
    func setVolume(_ value: Float) { backend.setVolume(value) }
}
