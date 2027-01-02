import MediaPlayerCore
import TelegramMedia
import Foundation
import SwiftSignalKit
import TelegramCore
import RangeSet
import LottiePlayer

final class HLSVideoNativeContentView: UniversalVideoContentView {
    let view = MediaPlayerView()
    private let session: HLSSession
    private let partStore: HLSNativePartStore
    private let playerSource = HLSNativePlayerSource()
    private let player: ChunkMediaPlayerV2

    private let approximateDuration: Double
    private var reportedDuration: Double?
    private var requestedBaseRate: Double
    private var volume: Float
    private var seekId: Int = 0
    private var playerStatusDisposable: Disposable?

    private let _status = ValuePromise<MediaPlayerStatus>()
    var status: Signal<MediaPlayerStatus, NoError> { _status.get() }

    private let _bufferingStatus = Promise<(RangeSet<Int64>, Int64)?>(nil)
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { _bufferingStatus.get() }

    init?(engine: TelegramEngine, userLocation: MediaResourceUserLocation, fileReference: FileMediaReference, baseRate: Double, volume: Float, initialQuality: UniversalVideoContentVideoQuality, preventsCapture: Bool = false, readTiming: @escaping HLSPartTimingReader = { isolatedMediaTiming(path: $0, fragment: true, completion: $1) }) {
        guard let session = HLSSession(engine: engine, userLocation: userLocation, file: fileReference, quality: initialQuality) else {
            return nil
        }
        self.session = session
        self.partStore = HLSNativePartStore(engine: engine, files: session.files, readTiming: readTiming)
        self.approximateDuration = fileReference.media.duration ?? 0.0
        self.requestedBaseRate = baseRate
        self.volume = volume
        self.view.preventsCapture = preventsCapture
        self.player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(appliesContentFilter: false),
            source: self.playerSource,
            enableSound: true,
            baseRate: baseRate,
            volume: volume,
            playerSurface: self.view.surface
        )

        self.view.hasSentFramesToDisplay = { [weak session] in session?.send(.firstFrame) }
        self.playerStatusDisposable = (self.player.status
        |> deliverOnMainQueue).startStrict(next: { [weak self] status in
            guard let self else {
                return
            }
            self.reportedDuration = status.duration
            self._status.set(status)
            switch status.status {
            case let .buffering(_, whilePlaying): self.session.send(.status(isBuffering: true, isPlayRequested: whilePlaying))
            case .playing: self.session.send(.status(isBuffering: false, isPlayRequested: true))
            case .paused: self.session.send(.status(isBuffering: false, isPlayRequested: false))
            }
        })
        self.playerSource.onSeek = { [weak session] in session?.send(.seek($0)) }
        self.playerSource.onPlaybackState = { [weak self] position, isPlaying in
            guard let self else {
                return
            }
            self.session.send(.playhead(position, isPlaying: isPlaying, rate: self.requestedBaseRate))
        }
        session.onMake = { [partStore, weak session] part, header, segment in
            partStore.make(part, header: header, segment: segment) { session?.send(.made(part, audio: $0?.audio, video: $0?.video)) }
        }
        session.onRemove = { [partStore] in partStore.remove(keys: $0) }
        session.onShow = { [partStore, playerSource, _bufferingStatus] buffer in
            let parts = partStore.parts(for: buffer.parts)
            playerSource.partsPromise.set(.single(ChunkMediaPlayerPartsState(duration: buffer.duration, content: .parts(parts), startNotBefore: buffer.startNotBefore)))
            _bufferingStatus.set(.single(buffer.status))
        }
        session.open()
    }

    deinit {
        self.playerStatusDisposable?.dispose()
    }

    var duration: Double {
        reportedDuration.flatMap { $0 > 0 ? $0 : nil } ?? approximateDuration
    }

    func play() {
        self.session.send(.play)
        if self.reportedDuration == nil {
            self._status.set(MediaPlayerStatus(generationTimestamp: 0.0, duration: self.approximateDuration, dimensions: CGSize(), timestamp: 0.0, baseRate: self.requestedBaseRate, volume: self.volume, seekId: self.seekId, status: .buffering(initial: true, whilePlaying: true)))
        }
        self.player.play()
    }

    func pause() {
        self.session.send(.pause)
        self.player.pause()
    }

    func togglePlayPause() {
        self.player.togglePlayPause()
    }

    func setVolume(_ value: Float) {
        self.volume = value
        self.player.setVolume(volume: value)
    }

    func seek(_ timestamp: Double) {
        self.session.send(.willSeek)
        self.seekId += 1
        self.player.seek(timestamp: timestamp, play: nil)
    }

    func seek(_ timestamp: Double, play: Bool) {
        if play {
            self.session.send(.play)
        }
        self.session.send(.willSeek)
        self.seekId += 1
        self.player.seek(timestamp: timestamp, play: play)
    }

    func setActionAtEnd(_ value: MediaPlayerActionAtEnd) {
        player.actionAtEnd = value
    }

    func setBaseRate(_ baseRate: Double) {
        self.requestedBaseRate = baseRate
        self.player.setBaseRate(baseRate)
    }

    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {
        self.session.prefer(videoQuality)
    }

    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        let qualities = self.session.qualities
        return (qualities.shown, self.session.preferred, qualities.offered)
    }
}
