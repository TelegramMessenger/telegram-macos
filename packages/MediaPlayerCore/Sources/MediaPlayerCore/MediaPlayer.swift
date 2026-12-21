import Foundation
import SwiftSignalKit
import Postbox
import CoreMedia
import TelegramCore
import TelegramMediaPlayer
import ObjcUtils

private let traceEvents = false

struct MediaPlayerControlTimebase {
    let timebase: CMTimebase
    let isAudio: Bool

    init(audioTimebase: CMTimebase) {
        self.timebase = audioTimebase
        self.isAudio = true
    }

    init(videoTimebase: CMTimebase, at timestamp: CMTime) {
        CMTimebaseSetRate(videoTimebase, rate: 0)
        CMTimebaseSetTime(videoTimebase, time: timestamp)
        self.timebase = videoTimebase
        self.isAudio = false
    }
}

private enum MediaPlayerPlaybackAction {
    case play
    case pause
}



private final class MediaPlayerLoadedState {
    let frameSource: DecodedMediaFrameSource
    let mediaBuffers: DecodedMediaPlaybackBuffers
    let controlTimebase: MediaPlayerControlTimebase
    var lostAudioSession: Bool = false
    var requestedAudioEnd = false
    var extraVideoFrames: ([MediaTrackFrame], CMTime)?
    init(frameSource: DecodedMediaFrameSource, mediaBuffers: DecodedMediaPlaybackBuffers, controlTimebase: MediaPlayerControlTimebase) {
        self.frameSource = frameSource
        self.mediaBuffers = mediaBuffers
        self.controlTimebase = controlTimebase
    }
    deinit {
        var bp:Int = 0
        bp += 1
    }
}

private struct MediaPlayerSeekState {
    let duration: Double
}

private enum MediaPlayerState {
    case empty
    case seeking(frameSource: DecodedMediaFrameSource, timestamp: Double, seekState: MediaPlayerSeekState?, disposable: Disposable, action: MediaPlayerPlaybackAction, enableSound: Bool)
    case paused(MediaPlayerLoadedState)
    case playing(MediaPlayerLoadedState)
}

public enum MediaPlayerActionAtEnd {
    case loop((() -> Void)?)
    case action(() -> Void)
    case loopDisablingSound(() -> Void)
    case stop
}

final class MediaPlayerAudioRendererContext {
    let renderer: MediaPlayerAudioRenderer
    private var requestedRate: Double?
    
    init(renderer: MediaPlayerAudioRenderer) {
        self.renderer = renderer
    }

    func start() {
        requestedRate = nil
        renderer.start()
    }

    func stop() {
        requestedRate = nil
        renderer.stop()
    }

    func setRate(_ rate: Double) {
        guard requestedRate != rate else { return }
        requestedRate = rate
        renderer.setRate(rate)
    }
}

final class MediaPlayerTickTimer {
    private let timer: DispatchSourceTimer

    init(queue: Queue, after delay: Double, tick: @escaping () -> Void) {
        self.timer = DispatchSource.makeTimerSource(queue: queue.queue)
        self.timer.setEventHandler(handler: tick)
        self.schedule(after: delay)
        self.timer.resume()
    }

    func schedule(after delay: Double) {
        self.timer.schedule(deadline: .now() + delay)
    }

    deinit {
        self.timer.cancel()
    }
}

func mediaPlayerLimitingStatus(video: MediaTrackFrameBufferStatus?, audio: MediaTrackFrameBufferStatus?) -> MediaTrackFrameBufferStatus? {
    switch (video, audio) {
    case (nil, _), (_, .buffering):
        return audio
    case (_, nil), (.buffering, _):
        return video
    case let (.full(videoEnd), .full(audioEnd)):
        return audioEnd < videoEnd ? audio : video
    case let (.finished(videoEnd), .finished(audioEnd)):
        return audioEnd < videoEnd ? video : audio
    case (.full, .finished):
        return video
    case (.finished, .full):
        return audio
    }
}

private final class MediaPlayerContext {
    private let queue: Queue
    
    private let postbox: Postbox
    private let userLocation: MediaResourceUserLocation
    private let userContentType: MediaResourceUserContentType
    private let resourceReference: MediaResourceReference
    private let isolateDecoder: Bool
    private let appliesContentFilter: Bool
    private let resourceSize: Int64?
    private let streamable: Bool
    private let video: Bool
    private let isSeekable: Bool
    private let preferSoftwareDecoding: Bool
    private var enableSound: Bool
    private var baseRate: Double
    private var volume: Float
    private let fetchAutomatically: Bool
    private var playAndRecord: Bool
    private var seekId: Int = 0
    
    private var state: MediaPlayerState = .empty {
        didSet {
            assert(queue.isCurrent())
        }
    }
    private let audioFeatureTap: (any MediaPlayerAudioTap)?
    private var audioRenderer: MediaPlayerAudioRendererContext?
    private var forceAudioToSpeaker = false
    fileprivate let videoRenderer: VideoPlayerProxy
    
    func primeAudioFeatures() {
        self.audioRenderer?.renderer.primeAudioFeatures()
    }

    private var tickTimer: MediaPlayerTickTimer?
    
    private var lastStatusUpdateTimestamp: Double?
    private let playerStatus: ValuePromise<MediaPlayerStatus>
    
    fileprivate var actionAtEnd: MediaPlayerActionAtEnd = .stop
    
    fileprivate var timebasePromise: Promise<CMTimebase?> = Promise()
    
    private var stoppedAtEnd = false
    private var pausedForVisibility = false
    
    init(queue: Queue, playerStatus: ValuePromise<MediaPlayerStatus>, postbox: Postbox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, resourceReference: MediaResourceReference, streamable: Bool, video: Bool, isSeekable: Bool, preferSoftwareDecoding: Bool, playAutomatically: Bool, enableSound: Bool, baseRate: Double, volume: Float, fetchAutomatically: Bool, playAndRecord: Bool, audioFeatureTap: (any MediaPlayerAudioTap)?, resourceSize: Int64?, appliesContentFilter: Bool) {
        self.appliesContentFilter = appliesContentFilter
        assert(queue.isCurrent())
        
        self.queue = queue
        self.playerStatus = playerStatus
        self.audioFeatureTap = audioFeatureTap
        self.postbox = postbox
        self.userLocation = userLocation
        self.userContentType = userContentType
        self.resourceReference = resourceReference
        self.isolateDecoder = true
        self.resourceSize = resourceSize
        self.streamable = streamable
        self.video = video
        self.isSeekable = isSeekable
        self.preferSoftwareDecoding = preferSoftwareDecoding
        self.enableSound = enableSound
        self.baseRate = baseRate
        self.volume = volume
        self.fetchAutomatically = fetchAutomatically
        self.playAndRecord = playAndRecord
        
        self.videoRenderer = VideoPlayerProxy(queue: queue)
        
        self.videoRenderer.visibilityUpdated = { [weak self] value in
            assert(queue.isCurrent())
            
            guard let self, !self.enableSound else { return }
            switch self.state {
            case .empty:
                if value && playAutomatically {
                    self.play()
                }
            case .paused, .seeking(_, _, _, _, .pause, _):
                if value && (playAutomatically || self.pausedForVisibility) {
                    self.play()
                }
            case .playing, .seeking(_, _, _, _, .play, _):
                if !value {
                    self.pause(lostAudioSession: false, forVisibility: true)
                }
            }
        }

        self.videoRenderer.takeFrameAndQueue = (queue, { [weak self] in
            assert(queue.isCurrent())
            
            if let strongSelf = self {
                var maybeLoadedState: MediaPlayerLoadedState?
                
                switch strongSelf.state {
                case .empty:
                    return .noFrames
                case let .paused(state):
                    maybeLoadedState = state
                case let .playing(state):
                    maybeLoadedState = state
                case .seeking:
                    return .noFrames
                }
                
                if let loadedState = maybeLoadedState, let videoBuffer = loadedState.mediaBuffers.videoBuffer {
                    if let (extraVideoFrames, atTime) = loadedState.extraVideoFrames {
                        loadedState.extraVideoFrames = nil
                        return .restoreState(frames: extraVideoFrames, atTimestamp: atTime, soft: false)
                    } else {
                        return videoBuffer.takeFrame()
                    }
                } else {
                    return .noFrames
                }
            } else {
                return .noFrames
            }

        })
    }
    
    deinit {
        assert(self.queue.isCurrent())
        
        if case let .seeking(_, _, _, disposable, _, _) = self.state {
            disposable.dispose()
        }
    }

    private func publishSeekingStatus(timestamp: Double, seekState: MediaPlayerSeekState?, action: MediaPlayerPlaybackAction) {
        let duration = seekState?.duration ?? 0.0
        let position = duration == 0.0 ? max(timestamp, 0.0) : min(max(timestamp, 0.0), duration)
        self.playerStatus.set(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: duration, dimensions: .zero, timestamp: position, baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: .buffering(initial: false, whilePlaying: action == .play)))
    }

    private func updateSeekAction(_ action: MediaPlayerPlaybackAction) {
        guard case let .seeking(source, timestamp, seekState, disposable, previous, enableSound) = self.state, previous != action else { return }
        self.state = .seeking(frameSource: source, timestamp: timestamp, seekState: seekState, disposable: disposable, action: action, enableSound: enableSound)
        self.publishSeekingStatus(timestamp: timestamp, seekState: seekState, action: action)
    }

    fileprivate func seek(timestamp: Double, play: Bool? = nil) {
        assert(self.queue.isCurrent())

        if let play {
            self.pausedForVisibility = false
            self.seek(timestamp: timestamp, action: play ? .play : .pause)
            return
        }
        let action: MediaPlayerPlaybackAction
        switch self.state {
        case .empty, .paused:
            action = .pause
        case .playing:
            action = .play
        case let .seeking(_, _, _, _, currentAction, _):
            action = currentAction
        }
        self.seek(timestamp: timestamp, action: action)
    }
    
    private func seek(timestamp: Double, action: MediaPlayerPlaybackAction) {
        assert(self.queue.isCurrent())
        
        self.stoppedAtEnd = false

        var loadedState: MediaPlayerLoadedState?
        var seekState: MediaPlayerSeekState?
        switch self.state {
        case .empty:
            break
        case let .playing(currentLoadedState):
            loadedState = currentLoadedState
        case let .paused(currentLoadedState):
            loadedState = currentLoadedState
        case let .seeking(_, previousTimestamp, seekStateValue, previousDisposable, _, previousEnableSound):
            if previousTimestamp.isEqual(to: timestamp) && self.enableSound == previousEnableSound {
                self.updateSeekAction(action)
                return
            } else {
                seekState = seekStateValue
                previousDisposable.dispose()
            }
        }

        self.tickTimer = nil
        if let loadedState = loadedState {
            self.seekId += 1

            if loadedState.controlTimebase.isAudio {
                self.audioRenderer?.setRate(0.0)
            } else {
                if !CMTimebaseGetRate(loadedState.controlTimebase.timebase).isEqual(to: 0.0) {
                    CMTimebaseSetRate(loadedState.controlTimebase.timebase, rate: 0.0)
                }
            }
            var duration: Double = 0.0
            if let videoTrackFrameBuffer = loadedState.mediaBuffers.videoBuffer {
                duration = max(duration, CMTimeGetSeconds(videoTrackFrameBuffer.duration))
            }

            if let audioTrackFrameBuffer = loadedState.mediaBuffers.audioBuffer {
                duration = max(duration, CMTimeGetSeconds(audioTrackFrameBuffer.duration))
            }
            seekState = MediaPlayerSeekState(duration: duration)
        }
        self.publishSeekingStatus(timestamp: timestamp, seekState: seekState, action: action)

        let frameSource: DecodedMediaFrameSource
        if self.isolateDecoder {
            frameSource = IsolatedMediaFrameSource(queue: self.queue, postbox: self.postbox, userLocation: self.userLocation, userContentType: self.userContentType, resourceReference: self.resourceReference, streamable: self.streamable, video: self.video, audio: self.enableSound, preferSoftwareDecoding: self.preferSoftwareDecoding, fetchAutomatically: self.fetchAutomatically, resourceSize: self.resourceSize, appliesContentFilter: self.appliesContentFilter)
        } else {
            let source = FFMpegMediaFrameSource(queue: self.queue, postbox: self.postbox, userLocation: self.userLocation, userContentType: self.userContentType, resourceReference: self.resourceReference, tempFilePath: nil, limitedFileRange: nil, streamable: self.streamable, isSeekable: self.isSeekable, video: self.video, preferSoftwareDecoding: self.preferSoftwareDecoding, fetchAutomatically: self.fetchAutomatically)
            frameSource = LocalMediaFrameSource(queue: self.queue, source: source)
        }
        let disposable = MetaDisposable()
        self.state = .seeking(frameSource: frameSource, timestamp: timestamp, seekState: seekState, disposable: disposable, action: action, enableSound: self.enableSound)

        self.lastStatusUpdateTimestamp = nil
        
        let seekResult = frameSource.seek(timestamp: timestamp) |> deliverOn(self.queue)
        
        disposable.set(seekResult.start(next: { [weak self] seekResult in
            if let strongSelf = self {
                var result: DecodedMediaFrameSourceSeekResult?
                seekResult.with { object in
                    assert(strongSelf.queue.isCurrent())
                    result = object
                }
                if let result = result {
                    strongSelf.seekingCompleted(seekResult: result)
                } else {
                    assertionFailure()
                }
            }
            }, error: { [weak self, weak disposable] _ in
                guard let self, self.isolateDecoder, let disposable,
                      case let .seeking(_, failedTimestamp, failedState, currentDisposable, _, _) = self.state,
                      currentDisposable as AnyObject === disposable else { return }
                self.state = .empty
                disposable.dispose()
                self.audioRenderer?.setRate(0.0)
                self.videoRenderer.state = nil
                self.videoRenderer.flush(removeImage: true)
                self.playerStatus.set(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: failedState?.duration ?? 0, dimensions: .zero, timestamp: max(0, failedTimestamp), baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: .paused))
        }))
    }
    
    fileprivate func seekingCompleted(seekResult: DecodedMediaFrameSourceSeekResult) {
        if traceEvents {
            print("seekingCompleted at \(CMTimeGetSeconds(seekResult.timestamp))")
        }
        
        assert(self.queue.isCurrent())
        
        guard case let .seeking(frameSource, _, _, _, action, _) = self.state else {
            assertionFailure()
            return
        }
        
        var buffers = seekResult.buffers
        if !self.enableSound {
            buffers = DecodedMediaPlaybackBuffers(audioBuffer: nil, videoBuffer: buffers.videoBuffer)
        }
        
        buffers.audioBuffer?.statusUpdated = { [weak self] in
            self?.tick()
        }
        buffers.videoBuffer?.statusUpdated = { [weak self] in
            self?.tick()
        }
        let controlTimebase: MediaPlayerControlTimebase
        
        if let _ = buffers.audioBuffer {
            let renderer: MediaPlayerAudioRenderer
            if let currentRenderer = self.audioRenderer {
                currentRenderer.renderer.endRequestingFrames()
                renderer = currentRenderer.renderer
                self.videoRenderer.flush()
            } else {
                let queue = self.queue
                renderer = MediaPlayerAudioRenderer(playAndRecord: self.playAndRecord, forceAudioToSpeaker: self.forceAudioToSpeaker, baseRate: self.baseRate, volume: self.volume, audioFeatureTap: self.audioFeatureTap, updatedRate: { [weak self] in
                    queue.async {
                        if let strongSelf = self {
                            strongSelf.tick()
                        }
                    }
                    }, audioPaused: { [weak self] in
                        queue.async {
                            if let strongSelf = self {
                                if strongSelf.enableSound {
                                    strongSelf.pause(lostAudioSession: true)
                                } else {
                                    strongSelf.seek(timestamp: 0.0, action: .play)
                                }
                            }
                        }
                })
                self.audioRenderer = MediaPlayerAudioRendererContext(renderer: renderer)
                self.audioRenderer?.start()
            }
            
            controlTimebase = MediaPlayerControlTimebase(audioTimebase: renderer.audioTimebase)
        } else {
            self.audioRenderer?.stop()
            self.audioRenderer = nil
            
            let timebase = createTimebase()!.takeRetainedValue()
            controlTimebase = MediaPlayerControlTimebase(videoTimebase: timebase, at: seekResult.timestamp)
        }
        
        let loadedState = MediaPlayerLoadedState(frameSource: frameSource, mediaBuffers: buffers, controlTimebase: controlTimebase)
        loadedState.extraVideoFrames = seekResult.videoPreroll(isInitial: self.seekId == 0)
        self.timebasePromise.set(.single(loadedState.controlTimebase.timebase))

        if let audioRenderer = self.audioRenderer?.renderer {
            let queue = self.queue
            audioRenderer.flushBuffers(at: seekResult.timestamp, completion: { [weak self] in
                queue.async { [weak self] in
                    guard let self, case let .seeking(currentSource, _, _, _, currentAction, _) = self.state,
                          currentSource === frameSource else { return }
                    switch currentAction {
                    case .play:
                        self.state = .playing(loadedState)
                        self.audioRenderer?.start()
                    case .pause:
                        self.state = .paused(loadedState)
                    }
                    self.lastStatusUpdateTimestamp = nil
                    self.tick()
                }
            })
        } else {
            switch action {
            case .play:
                self.state = .playing(loadedState)
            case .pause:
                self.state = .paused(loadedState)
            }
            self.lastStatusUpdateTimestamp = nil
            self.tick()
        }
    }
    
    fileprivate func seekAndPlay(timestamp: Double?, enableSound: Bool, playAndRecord: Bool) {
        assert(self.queue.isCurrent())
        let soundChanged = self.enableSound != enableSound
        self.enableSound = enableSound
        self.playAndRecord = playAndRecord
        if timestamp == nil && (!soundChanged || self.stoppedAtEnd) {
            self.play()
            return
        }
        switch self.state {
        case .empty:
            self.play(initialTimestamp: timestamp ?? 0)
        case let .seeking(_, pending, _, _, _, _):
            self.seek(timestamp: timestamp ?? pending, action: .play)
        case let .paused(loaded), let .playing(loaded):
            self.seek(timestamp: timestamp ?? CMTimebaseGetTime(loaded.controlTimebase.timebase).seconds, action: .play)
        }
    }

    fileprivate func play(initialTimestamp: Double = 0.0) {
        assert(self.queue.isCurrent())
        self.pausedForVisibility = false
        
        switch self.state {
        case .empty:
            self.stoppedAtEnd = false
            self.lastStatusUpdateTimestamp = nil
            if self.enableSound {
                let queue = self.queue
                let renderer = MediaPlayerAudioRenderer( playAndRecord: self.playAndRecord, forceAudioToSpeaker: self.forceAudioToSpeaker, baseRate: self.baseRate, volume: self.volume, audioFeatureTap: self.audioFeatureTap, updatedRate: { [weak self] in
                    queue.async {
                        if let strongSelf = self {
                            strongSelf.tick()
                        }
                    }
                    }, audioPaused: { [weak self] in
                        queue.async {
                            if let strongSelf = self {
                                if strongSelf.enableSound {
                                    strongSelf.pause(lostAudioSession: true)
                                } else {
                                    strongSelf.seek(timestamp: 0.0, action: .play)
                                }
                            }
                        }
                })
                self.audioRenderer = MediaPlayerAudioRendererContext(renderer: renderer)
                self.audioRenderer?.start()
            }
            self.seek(timestamp: initialTimestamp, action: .play)
        case .seeking:
            self.stoppedAtEnd = false
            self.updateSeekAction(.play)
            self.lastStatusUpdateTimestamp = nil
        case let .paused(loadedState):
            if loadedState.lostAudioSession && !self.stoppedAtEnd {
                self.stoppedAtEnd = false
                let timestamp = CMTimeGetSeconds(CMTimebaseGetTime(loadedState.controlTimebase.timebase))
                self.seek(timestamp: timestamp, action: .play)
            } else {
                self.lastStatusUpdateTimestamp = nil
                if self.stoppedAtEnd {
                    self.stoppedAtEnd = false
                    self.seek(timestamp: 0.0, action: .play)
                } else {
                    self.state = .playing(loadedState)
                    self.tick()
                }
            }
        case .playing:
            self.stoppedAtEnd = false
        }
    }
    
    fileprivate func playOnceWithSound(playAndRecord: Bool) {
        assert(self.queue.isCurrent())
        
        if !self.enableSound {
            self.lastStatusUpdateTimestamp = nil
            self.enableSound = true
            self.playAndRecord = playAndRecord
            self.seek(timestamp: 0.0, action: .play)
        }
    }
    
    fileprivate func toggleSoundEnabled() {
        assert(self.queue.isCurrent())
        
        var loadedState: MediaPlayerLoadedState?
        switch self.state {
        case .empty:
            break
        case let .playing(currentLoadedState):
            loadedState = currentLoadedState
        case let .paused(currentLoadedState):
            loadedState = currentLoadedState
        case let .seeking(_, timestamp, _, disposable, action, _):
            self.state = .empty
            disposable.dispose()
            self.enableSound = !self.enableSound
            self.seek(timestamp: timestamp, action: action)
        }
        
        if let loadedState = loadedState {
            self.enableSound = !self.enableSound
            let timestamp = CMTimeGetSeconds(CMTimebaseGetTime(loadedState.controlTimebase.timebase))
            self.lastStatusUpdateTimestamp = timestamp
            self.seek(timestamp: timestamp)
        }
        
    }
    
    fileprivate func setSoundEnabled(_ value: Bool, playAndRecord: Bool? = nil) {
        assert(self.queue.isCurrent())
        if let playAndRecord { self.playAndRecord = playAndRecord }
        if case .empty = state {
            enableSound = value
        } else if enableSound != value {
            toggleSoundEnabled()
        }
    }
    
    
    private func refreshPendingSeekStatus() {
        guard case let .seeking(_, timestamp, seekState, _, action, _) = self.state else { return }
        self.publishSeekingStatus(timestamp: timestamp, seekState: seekState, action: action)
    }

    fileprivate func setBaseRate(_ baseRate: Double) {
        let changed = self.baseRate != baseRate
        self.baseRate = baseRate
        if changed { self.refreshPendingSeekStatus() }
        self.lastStatusUpdateTimestamp = nil
        self.tick()
        self.audioRenderer?.renderer.setBaseRate(baseRate)
    }
    
    fileprivate func pause(lostAudioSession: Bool, forVisibility: Bool = false) {
        assert(self.queue.isCurrent())
        self.pausedForVisibility = forVisibility
        
        switch self.state {
        case .empty:
            break
        case .seeking:
            self.updateSeekAction(.pause)
            self.lastStatusUpdateTimestamp = nil
        case let .paused(loadedState):
            if lostAudioSession {
                loadedState.lostAudioSession = true
            }
        case let .playing(loadedState):
            if lostAudioSession {
                loadedState.lostAudioSession = true
            }
            self.state = .paused(loadedState)
            self.lastStatusUpdateTimestamp = nil
            self.tick()
        }
    }
    
    
    fileprivate func togglePlayPause() {
        assert(self.queue.isCurrent())
        
        switch self.state {
        case .empty:
            self.play()
        case let .seeking(_, _, _, _, action, _):
            switch action {
            case .play:
                self.pause(lostAudioSession: false)
            case .pause:
                self.play()
            }
        case .paused:
            self.play()
        case .playing:
            self.pause(lostAudioSession: false)
        }
    }
    
    fileprivate func setVolume(_ volume: Float) {
        assert(self.queue.isCurrent())
        let changed = self.volume != volume
        self.volume = volume
        audioRenderer?.renderer.setVolume(volume)
        if changed { self.refreshPendingSeekStatus() }
    }
    
    private func failPlayback(_ loadedState: MediaPlayerLoadedState, timestamp: Double) {
        self.tickTimer = nil
        self.state = .empty
        loadedState.extraVideoFrames = nil
        CMTimebaseSetRate(loadedState.controlTimebase.timebase, rate: 0)
        self.audioRenderer?.renderer.endRequestingFrames()
        self.audioRenderer?.setRate(0)
        self.audioRenderer?.stop()
        self.audioRenderer = nil
        self.videoRenderer.state = nil
        self.videoRenderer.flush(removeImage: true)
        self.timebasePromise.set(.single(nil))
        let duration = max(loadedState.mediaBuffers.audioBuffer?.duration.seconds ?? 0, loadedState.mediaBuffers.videoBuffer?.duration.seconds ?? 0)
        self.playerStatus.set(MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: duration, dimensions: .zero, timestamp: max(0, timestamp), baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: .paused))
    }

    private func scheduleTick(after delay: Double) {
        if let tickTimer = self.tickTimer {
            tickTimer.schedule(after: delay)
        } else {
            self.tickTimer = MediaPlayerTickTimer(queue: self.queue, after: delay) { [weak self] in
                self?.tick()
            }
        }
    }

    private func cancelTick() {
        if self.tickTimer != nil {
            self.tickTimer = nil
        }
    }

    private func tick() {
        var maybeLoadedState: MediaPlayerLoadedState?
        
        switch self.state {
        case .empty:
            return
        case let .paused(state):
            maybeLoadedState = state
        case let .playing(state):
            maybeLoadedState = state
        case .seeking:
            return
        }
        
        guard let loadedState = maybeLoadedState else {
            return
        }
        
        let timestamp = CMTimeGetSeconds(CMTimebaseGetTime(loadedState.controlTimebase.timebase))
        if loadedState.mediaBuffers.audioBuffer?.hasFailed == true || loadedState.mediaBuffers.videoBuffer?.hasFailed == true {
            self.failPlayback(loadedState, timestamp: timestamp)
            return
        }
        if traceEvents {
            print("tick at \(timestamp)")
        }
        
        var duration: Double = 0.0
        var videoStatus: MediaTrackFrameBufferStatus?
        if let videoTrackFrameBuffer = loadedState.mediaBuffers.videoBuffer {
            videoStatus = videoTrackFrameBuffer.status(at: timestamp)
            duration = max(duration, CMTimeGetSeconds(videoTrackFrameBuffer.duration))
        }
        
        var audioStatus: MediaTrackFrameBufferStatus?
        if let audioTrackFrameBuffer = loadedState.mediaBuffers.audioBuffer {
            audioStatus = audioTrackFrameBuffer.status(at: timestamp)
            duration = max(duration, CMTimeGetSeconds(audioTrackFrameBuffer.duration))
        }
        
        var performActionAtEndNow = false
        
        let worstStatus = mediaPlayerLimitingStatus(video: videoStatus, audio: audioStatus)

        var rate = 0.0
        var buffering = false
        switch worstStatus {
        case let .full(until) where until.isFinite:
            if case .playing = self.state {
                rate = self.baseRate
                self.scheduleTick(after: max(0.0, until - timestamp) / self.baseRate)
            } else {
                self.cancelTick()
            }
        case let .finished(at) where at.isFinite:
            let remaining = max(0.0, at - timestamp) / self.baseRate
            if remaining.isLessThanOrEqualTo(0.0) {
                performActionAtEndNow = true
                self.cancelTick()
            } else if case .playing = self.state {
                rate = self.baseRate
                self.scheduleTick(after: remaining)
            } else {
                self.cancelTick()
            }
        case .buffering:
            buffering = true
            self.scheduleTick(after: 0.3)
        default:
            buffering = true
            self.cancelTick()
        }

        var reportRate = rate

        if loadedState.controlTimebase.isAudio {
            self.audioRenderer?.setRate(rate)
            if !rate.isZero, let audioRenderer = self.audioRenderer {
                let timebaseRate = CMTimebaseGetRate(audioRenderer.renderer.audioTimebase)
                if !timebaseRate.isEqual(to: rate) {
                    reportRate = timebaseRate
                }
            }
        } else {
            if !CMTimebaseGetRate(loadedState.controlTimebase.timebase).isEqual(to: rate) {
                CMTimebaseSetRate(loadedState.controlTimebase.timebase, rate: rate)
            }
        }
        
        if let videoTrackFrameBuffer = loadedState.mediaBuffers.videoBuffer, videoTrackFrameBuffer.hasFrames {
            self.videoRenderer.state = (loadedState.controlTimebase.timebase, true, videoTrackFrameBuffer.rotationAngle, videoTrackFrameBuffer.aspect)
        }
        
        var requestAudioEnd = false
        if case .finished = audioStatus, !loadedState.requestedAudioEnd {
            loadedState.requestedAudioEnd = true
            requestAudioEnd = true
        }
        if let audioRenderer = self.audioRenderer, let audioTrackFrameBuffer = loadedState.mediaBuffers.audioBuffer, audioTrackFrameBuffer.hasFrames || requestAudioEnd {
            let queue = self.queue
            audioRenderer.renderer.beginRequestingFrames(queue: queue.queue, takeFrame: { [weak audioTrackFrameBuffer] in
                assert(queue.isCurrent())
                if let audioTrackFrameBuffer = audioTrackFrameBuffer {
                    return audioTrackFrameBuffer.takeFrame()
                } else {
                    return .noFrames
                }
            })
        }
        
        var statusTimestamp = CACurrentMediaTime()
        let playbackStatus: MediaPlayerPlaybackStatus
        if buffering {
            var whilePlaying = false
            if case .playing = self.state {
                whilePlaying = true
            }
            playbackStatus = .buffering(initial: false, whilePlaying: whilePlaying)
        } else if !rate.isZero {
            if reportRate.isZero {
                //playbackStatus = .buffering(initial: false, whilePlaying: true)
                playbackStatus = .playing
                statusTimestamp = 0.0
            } else {
                playbackStatus = .playing
            }
        } else {
            if performActionAtEndNow && !self.stoppedAtEnd, case .loop = self.actionAtEnd, case .playing = self.state {
                playbackStatus = .playing
            } else {
                playbackStatus = .paused
            }
        }
        if self.lastStatusUpdateTimestamp == nil || self.lastStatusUpdateTimestamp! < statusTimestamp + 500 {
            lastStatusUpdateTimestamp = statusTimestamp
            let status = MediaPlayerStatus(generationTimestamp: statusTimestamp, duration: duration, dimensions: CGSize(), timestamp: min(max(timestamp, 0.0), duration), baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: playbackStatus)
            self.playerStatus.set(status)
        }
        
        
        if performActionAtEndNow {
            if !self.stoppedAtEnd {
                switch self.actionAtEnd {
                case let .loop(f):
                    self.stoppedAtEnd = false
                    self.seek(timestamp: 0.0, action: .play)
                    f?()
                case .stop:
                    self.stoppedAtEnd = true
                    self.pause(lostAudioSession: false)
                case let .action(f):
                    self.stoppedAtEnd = true
                    self.pause(lostAudioSession: false)
                    f()
                case let .loopDisablingSound(f):
                    self.stoppedAtEnd = false
                    self.enableSound = false
                    self.seek(timestamp: 0.0, action: .play)
                    f()
                }
            }
        }
    }
}

public enum MediaPlayerPlaybackStatus: Equatable {
    case playing
    case paused
    case buffering(initial: Bool, whilePlaying: Bool)
}

public struct MediaPlayerStatus: Equatable {
    public let generationTimestamp: Double
    public let duration: Double
    public let dimensions: CGSize
    public let timestamp: Double
    public let baseRate: Double
    public let volume: Float
    public let seekId: Int
    public let status: MediaPlayerPlaybackStatus
    public init(generationTimestamp: Double, duration: Double, dimensions: CGSize, timestamp: Double, baseRate: Double, volume: Float, seekId: Int, status: MediaPlayerPlaybackStatus) {
        self.generationTimestamp = generationTimestamp
        self.duration = duration
        self.dimensions = dimensions
        self.timestamp = timestamp
        self.baseRate = baseRate
        self.volume = volume
        self.seekId = seekId
        self.status = status
    }
}


public extension MediaPlayerStatus {
    func withUpdatedVolume(_ volume: Float) -> MediaPlayerStatus {
        return MediaPlayerStatus(generationTimestamp: self.generationTimestamp, duration: self.duration, dimensions: self.dimensions, timestamp: self.timestamp, baseRate: self.baseRate, volume: volume, seekId: self.seekId, status: self.status)
    }
    func withUpdatedTimestamp(_ timestamp: Double) -> MediaPlayerStatus {
        return MediaPlayerStatus(generationTimestamp: self.generationTimestamp, duration: self.duration, dimensions: self.dimensions, timestamp: timestamp, baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: self.status)
    }
    func withUpdatedDuration(_ duration: Double) -> MediaPlayerStatus {
        return MediaPlayerStatus(generationTimestamp: self.generationTimestamp, duration: duration, dimensions: self.dimensions, timestamp: self.timestamp, baseRate: self.baseRate, volume: self.volume, seekId: self.seekId, status: self.status)
    }
}

public final class MediaPlayer {

    private let queue = Queue()
    private var contextRef: QueueLocalObject<MediaPlayerContext>
    
    private let timebasePromise:Promise<CMTimebase?> = Promise()
    
    public var timebase: Signal<CMTimebase?, NoError> {
        return timebasePromise.get()
    }
    
    private let statusValue = ValuePromise<MediaPlayerStatus>(ignoreRepeated: true)
    
    public var status: Signal<MediaPlayerStatus, NoError> {
        return self.statusValue.get()
    }
    
    public let audioFeatureTap: (any MediaPlayerAudioTap)?

    public func primeAudioFeatures() {
        self.contextRef.with { $0.primeAudioFeatures() }
    }

    public var actionAtEnd: MediaPlayerActionAtEnd = .stop {
        didSet {
            let value = self.actionAtEnd
            contextRef.with { context in
                context.actionAtEnd = value
            }
        }
    }
    
    public init(postbox: Postbox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, reference: MediaResourceReference, streamable: Bool, video: Bool, preferSoftwareDecoding: Bool, isSeekable: Bool = true, playAutomatically: Bool = false, enableSound: Bool, baseRate: Double = 1.0, volume: Float = 0.8, fetchAutomatically: Bool, playAndRecord: Bool = false, keepAudioSessionWhilePaused _: Bool = true, initialTimebase _: CMTimebase? = nil, extractsAudioFeatures: Bool = false, isolateDecoder _: Bool = false, resourceSize: Int64? = nil, appliesContentFilter: Bool = true) {
        
        self.statusValue.set(MediaPlayerStatus(generationTimestamp: 0.0, duration: 0.0, dimensions: CGSize(), timestamp: 0.0, baseRate: baseRate, volume: volume, seekId: 0, status: .paused))
        
        let audioFeatureTap = extractsAudioFeatures ? MediaPlayerAudioFeatureHooks.makeTap?() : nil
        self.audioFeatureTap = audioFeatureTap
        let statusValue = self.statusValue
        
        let queue = self.queue
        self.contextRef = QueueLocalObject(queue: queue, generate: {
            return MediaPlayerContext(queue: queue, playerStatus: statusValue, postbox: postbox, userLocation: userLocation, userContentType: userContentType, resourceReference: reference, streamable: streamable, video: video, isSeekable: isSeekable, preferSoftwareDecoding: preferSoftwareDecoding, playAutomatically: playAutomatically, enableSound: enableSound, baseRate: baseRate, volume: volume, fetchAutomatically: fetchAutomatically, playAndRecord: playAndRecord, audioFeatureTap: audioFeatureTap, resourceSize: resourceSize, appliesContentFilter: appliesContentFilter)

        })
        
        let timebasePromise = self.timebasePromise
        self.contextRef.with({ context in
            timebasePromise.set(context.timebasePromise.get())
        })

    }
    
    
    
    deinit {
        
    }
    
    public func play() {
        contextRef.with {
            $0.play()
        }
    }

    public func play(enableSound: Bool, playAndRecord: Bool) {
        contextRef.with {
            $0.seekAndPlay(timestamp: nil, enableSound: enableSound, playAndRecord: playAndRecord)
        }
    }

    public func seekAndPlay(timestamp: Double, enableSound: Bool, playAndRecord: Bool) {
        contextRef.with {
            $0.seekAndPlay(timestamp: timestamp, enableSound: enableSound, playAndRecord: playAndRecord)
        }
    }
    
    public func playOnceWithSound(playAndRecord: Bool) {
        contextRef.with {
            $0.playOnceWithSound(playAndRecord: playAndRecord)
        }
    }
    
    public func setSoundEnabled(_ value: Bool, playAndRecord: Bool? = nil) {
        contextRef.with {
            $0.setSoundEnabled(value, playAndRecord: playAndRecord)
        }
    }
    
    public func pause() {
        contextRef.with { context in
            context.pause(lostAudioSession: false)
        }
    }
    
    public func togglePlayPause() {
        contextRef.with { context in
            context.togglePlayPause()
        }
    }
    
    public func setVolume(_ volume: Float) {
        contextRef.with { context in
            context.setVolume(volume)
        }
    }
    
    public func seek(timestamp: Double) {
        contextRef.with { context in
            context.seek(timestamp: timestamp)
        }
    }

    public func seek(timestamp: Double, play: Bool?) {
        contextRef.with { context in
            context.seek(timestamp: timestamp, play: play)
        }
    }
    
    
    public func setBaseRate(_ baseRate: Double) {
        contextRef.with { context in
            context.setBaseRate(baseRate)
        }
    }
    
    public func attachPlayerView(_ node: MediaPlayerView) {
        self.attachPlayerSurface(node.surface)
    }

    public func attachPlayerSurface(_ surface: MediaPlayerSurface) {
        let handoff = QueueHandoff(surface)
        contextRef.with { context in
            context.videoRenderer.attachNode(handoff)
        }
    }
}
