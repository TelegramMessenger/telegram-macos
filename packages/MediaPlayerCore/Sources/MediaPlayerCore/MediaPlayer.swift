import Foundation
import LottiePlayer
import SwiftSignalKit
import TelegramCore
import TelegramRust
import MediaDecodeXPC
@_exported import MediaPlayerAudio
import PlatformServices

public typealias MediaPlayerClock = PlatformMediaClock

struct MediaPlayerControlTimebase {
    let clock: PlatformMediaClock
    let isAudio: Bool

    init(audioClock: PlatformMediaClock) {
        self.clock = audioClock
        self.isAudio = true
    }

    init(videoClock: PlatformMediaClock, at timestamp: Double) {
        videoClock.setRate(0)
        videoClock.setTime(timestamp)
        self.clock = videoClock
        self.isAudio = false
    }

    var seconds: Double { clock.seconds }

    var rate: Double {
        get { clock.rate }
        nonmutating set { if clock.rate != newValue { clock.setRate(newValue) } }
    }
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

final class MediaPlayerContext {
    private let queue: Queue
    private let makeSource: (MediaPlayerContext, TelegramPlayerOrder) -> IsolatedMediaFrameSource
    private let playerStatus: ValuePromise<MediaPlayerStatus>
    private let audioFeatureTap: (any MediaPlayerAudioTap)?
    private var rules: UInt64 = 0
    private var control: MediaPlayerControlTimebase?
    private var tickTimer: MediaPlayerTickTimer?
    private var sleepObservation: PlatformObservation?

    private(set) var source: IsolatedMediaFrameSource?
    private(set) var audioRenderer: MediaPlayerAudioRendererContext?
    fileprivate let videoRenderer: VideoPlayerProxy<MediaPlayerSurface>
    fileprivate let timebasePromise = Promise<MediaPlayerClock?>()
    var actionAtEnd: MediaPlayerActionAtEnd = .stop

    init(queue: Queue, playerStatus: ValuePromise<MediaPlayerStatus>, engine: TelegramEngine, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, resourceReference: MediaResourceReference, streamable: Bool, video: Bool, preferSoftwareDecoding: Bool, playAutomatically: Bool, enableSound: Bool, baseRate: Double, volume: Float, fetchAutomatically: Bool, playAndRecord: Bool, audioFeatureTap: (any MediaPlayerAudioTap)?, resourceSize: Int64?, appliesContentFilter: Bool, decoder: MediaDecodeClient = .shared) {
        self.queue = queue
        self.playerStatus = playerStatus
        self.audioFeatureTap = audioFeatureTap
        makeSource = { player, order in
            IsolatedMediaFrameSource(player: player, order: order, queue: queue, decoder: decoder, engine: engine, location: userLocation,
                                     contentType: userContentType, reference: resourceReference, hardware: !preferSoftwareDecoding,
                                     fetch: fetchAutomatically || streamable, resourceSize: resourceSize, appliesContentFilter: appliesContentFilter)
        }
        videoRenderer = VideoPlayerProxy(onMain: { Queue.mainQueue().async($0) }, onPlayer: { queue.async($0) })
        let flags: UInt64 = (video ? 1 : 0) | (playAutomatically ? 2 : 0) | (enableSound ? 4 : 0)
        rules = step(TelegramPlayerCreate, flags: flags, value: baseRate, end: Double(volume)).player
        videoRenderer.visibilityUpdated = { [weak self] value in
            self?.send(TelegramPlayerVisible, flags: value ? 1 : 0)
        }
        videoRenderer.takeFrameAndQueue = (queue, { [weak self] in self?.source?.takeVideo() ?? .noFrames })
        sleepObservation = Platform.current.workspace.observe(.willSleep) { [weak self] in
            queue.async { [weak self] in self?.send(TelegramPlayerSleep) }
        }
    }

    deinit {
        assert(queue.isCurrent())
        sleepObservation?.cancel()
        _ = loom_bridge_free(rules)
    }

    func primeAudioFeatures() {
        audioRenderer?.renderer.primeAudioFeatures()
    }

    func play() {
        send(TelegramPlayerPlay)
    }

    func pause() {
        send(TelegramPlayerPause)
    }

    fileprivate func togglePlayPause() {
        send(TelegramPlayerToggle)
    }

    func seek(timestamp: Double, play: Bool? = nil) {
        send(TelegramPlayerSeek, flags: play.map { $0 ? 3 : 1 } ?? 0, value: timestamp)
    }

    fileprivate func playOnceWithSound(playAndRecord: Bool) {
        send(TelegramPlayerPlayOnce)
    }

    func setSoundEnabled(_ value: Bool, playAndRecord: Bool? = nil) {
        send(TelegramPlayerSound, flags: value ? 1 : 0)
    }

    func setBaseRate(_ rate: Double) {
        send(TelegramPlayerRate, value: rate)
        audioRenderer?.renderer.setBaseRate(rate)
    }

    fileprivate func setVolume(_ volume: Float) {
        audioRenderer?.renderer.setVolume(volume)
        send(TelegramPlayerVolume, value: Double(volume))
    }

    private func send(_ event: TelegramPlayerEvent, generation: UInt64 = 0, flags: UInt64 = 0, value: Double = 0) {
        apply(step(event, generation: generation, flags: flags, value: value))
    }

    func step(_ event: TelegramPlayerEvent, generation: UInt64 = 0, track: TelegramPlayerTrack = TelegramPlayerAudio,
              flags: UInt64 = 0, value: Double = 0, end: Double = 0, duration: Double = 0) -> TelegramPlayerOrder {
        assert(queue.isCurrent())
        let onEnd: TelegramChunkEnd
        switch actionAtEnd {
        case .stop: onEnd = TelegramChunkEndStop
        case .action: onEnd = TelegramChunkEndAct
        case .loop: onEnd = TelegramChunkEndLoop
        case .loopDisablingSound: onEnd = TelegramChunkEndLoopWithoutSound
        }
        let time = event == TelegramPlayerTake ? 0 : control?.seconds ?? 0
        var call = TelegramPlayerCall(event: event, generation: generation, track: track, flags: flags,
                                      time: time, value: value, end: end, duration: duration, on_end: onEnd)
        var order = TelegramPlayerOrder()
        let result = telegram_player_step(rules, &call, MemoryLayout<TelegramPlayerCall>.size, &order, MemoryLayout<TelegramPlayerOrder>.size)
        precondition(result == TELEGRAM_RUST_DONE)
        return order
    }

    func apply(_ order: TelegramPlayerOrder) {
        switch order.action {
        case TelegramPlayerOpen, TelegramPlayerStartAndOpen:
            tickTimer = nil
            if control?.isAudio == true { audioRenderer?.setRate(0) } else { control?.rate = 0 }
            control = nil
            source = nil
            if order.action == TelegramPlayerStartAndOpen { _ = startAudio(order) }
            source = makeSource(self, order)
            publish(order)
            return
        case TelegramPlayerAudioClock:
            let renderer: MediaPlayerAudioRenderer
            if let audioRenderer {
                renderer = audioRenderer.renderer
                renderer.endRequestingFrames()
                videoRenderer.flush()
            } else {
                renderer = startAudio(order)
            }
            control = MediaPlayerControlTimebase(audioClock: renderer.clock)
            timebasePromise.set(.single(renderer.clock))
            let generation = order.generation
            renderer.flushBuffers(at: order.position) { [weak self, queue] in
                queue.async { [weak self] in self?.send(TelegramPlayerFlushed, generation: generation) }
            }
            return
        case TelegramPlayerVideoClock:
            audioRenderer?.stop()
            audioRenderer = nil
            let clock = Platform.current.audio.makeHostClock()
            control = MediaPlayerControlTimebase(videoClock: clock, at: order.position)
            timebasePromise.set(.single(clock))
            send(TelegramPlayerFlushed, generation: order.generation)
            return
        case TelegramPlayerBegin, TelegramPlayerUpdate:
            if order.action == TelegramPlayerBegin { audioRenderer?.start() }
            tick(order)
        case TelegramPlayerFailed, TelegramPlayerOpenFailed:
            source = nil
            tickTimer = nil
            if order.action == TelegramPlayerFailed {
                control?.rate = 0
                audioRenderer?.renderer.endRequestingFrames()
                audioRenderer?.setRate(0)
                audioRenderer?.stop()
                audioRenderer = nil
                timebasePromise.set(.single(nil))
            } else {
                audioRenderer?.setRate(0)
            }
            control = nil
            videoRenderer.state = nil
            videoRenderer.flush(removeImage: true)
        default:
            break
        }
        publish(order)
        if order.at_end == TelegramPlayerConfirm {
            let action = actionAtEnd
            let next = step(TelegramPlayerFinish, generation: order.generation)
            if next.action != TelegramPlayerIdle { apply(next) }
            guard next.at_end == TelegramPlayerAct else { return }
            switch action {
            case let .loop(f): f?()
            case let .action(f), let .loopDisablingSound(f): f()
            case .stop: break
            }
        } else {
            source?.perform(order)
        }
    }

    private func startAudio(_ order: TelegramPlayerOrder) -> MediaPlayerAudioRenderer {
        let renderer = MediaPlayerAudioRenderer(baseRate: order.base_rate, volume: Float(order.volume), audioFeatureTap: audioFeatureTap,
                                                updatedRate: { [weak self, queue] in
            queue.async { [weak self] in self?.send(TelegramPlayerTick) }
        })
        audioRenderer = MediaPlayerAudioRendererContext(renderer: renderer)
        audioRenderer?.start()
        return renderer
    }

    private func tick(_ order: TelegramPlayerOrder) {
        guard let control else { return }
        if order.timer < 0 {
            tickTimer = nil
        } else if let tickTimer {
            tickTimer.schedule(after: order.timer)
        } else {
            tickTimer = MediaPlayerTickTimer(queue: queue, after: order.timer) { [weak self] in self?.send(TelegramPlayerTick) }
        }
        if control.isAudio { audioRenderer?.setRate(order.rate) } else { control.rate = order.rate }
        if order.show_video != 0, let info = source?.video?.info {
            let aspect = info.height > 0 ? Double(info.width) / Double(info.height) : 1
            videoRenderer.state = (control.clock.nativeClock, true, info.rotationRadians, aspect)
        }
        if order.request_audio != 0, let source {
            audioRenderer?.renderer.beginRequestingFrames(queue: queue.queue) { [weak source] in
                source?.takeAudio() ?? .noFrames
            }
        }
    }

    private func publish(_ order: TelegramPlayerOrder) {
        let status: MediaPlayerPlaybackStatus
        switch order.report {
        case TelegramPlayerWaiting, TelegramPlayerWaitingToPlay:
            status = .buffering(initial: false, whilePlaying: order.report == TelegramPlayerWaitingToPlay)
        case TelegramPlayerPlaying:
            status = .playing
        case TelegramPlayerPaused, TelegramPlayerReportFailure:
            status = .paused
        default:
            return
        }
        let starting = order.rate != 0 && control?.isAudio == true && control?.rate == 0
        playerStatus.set(MediaPlayerStatus(generationTimestamp: starting ? 0 : PlatformClock.now, duration: order.duration,
                                           dimensions: .zero, timestamp: order.position, baseRate: order.base_rate, volume: Float(order.volume),
                                           seekId: Int(order.seek_id), status: status, isFailed: order.report == TelegramPlayerReportFailure))
    }
}

public enum MediaPlayerPlaybackStatus: Equatable {
    case playing
    case paused
    case buffering(initial: Bool, whilePlaying: Bool)
}

public struct MediaPlayerStatus: Equatable {
    public var generationTimestamp: Double
    public var duration: Double
    public let dimensions: CGSize
    public var timestamp: Double
    public let baseRate: Double
    public var volume: Float
    public let seekId: Int
    public let status: MediaPlayerPlaybackStatus
    public let isFailed: Bool
    public init(generationTimestamp: Double, duration: Double, dimensions: CGSize, timestamp: Double, baseRate: Double, volume: Float, seekId: Int, status: MediaPlayerPlaybackStatus, isFailed: Bool = false) {
        self.generationTimestamp = generationTimestamp
        self.duration = duration
        self.dimensions = dimensions
        self.timestamp = timestamp
        self.baseRate = baseRate
        self.volume = volume
        self.seekId = seekId
        self.status = status
        self.isFailed = isFailed
    }
}

public extension MediaPlayerStatus {
    var isPlayRequested: Bool { [.playing, .buffering(initial: true, whilePlaying: true), .buffering(initial: false, whilePlaying: true)].contains(status) }
    var moves: Bool {
        status == .playing && [timestamp, duration, baseRate, generationTimestamp].allSatisfy(\.isFinite) && min(duration, baseRate, generationTimestamp) > 0
    }
    func advanced(to time: Double) -> MediaPlayerStatus {
        var status = self
        if moves { status.timestamp = min(duration, max(0, timestamp + max(0, time - generationTimestamp) * baseRate)) }
        return status
    }
    func continues(_ last: MediaPlayerStatus) -> Bool {
        var expected = last.advanced(to: generationTimestamp)
        guard moves, last.moves, abs(expected.timestamp - timestamp) < 0.1 else { return false }
        (expected.timestamp, expected.generationTimestamp) = (timestamp, generationTimestamp)
        return expected == self
    }
}

public final class MediaPlayer {
    private let queue = Queue()
    private var contextRef: QueueLocalObject<MediaPlayerContext>
    
    private let timebasePromise: Promise<MediaPlayerClock?> = Promise()
    
    public var timebase: Signal<MediaPlayerClock?, NoError> {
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
    
    public init(engine: TelegramEngine, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, reference: MediaResourceReference, streamable: Bool, video: Bool, preferSoftwareDecoding: Bool, playAutomatically: Bool = false, enableSound: Bool, baseRate: Double = 1.0, volume: Float = cbrt(0.8), fetchAutomatically: Bool, playAndRecord: Bool = false, extractsAudioFeatures: Bool = false, resourceSize: Int64? = nil, appliesContentFilter: Bool = true) {
        
        self.statusValue.set(MediaPlayerStatus(generationTimestamp: 0.0, duration: 0.0, dimensions: CGSize(), timestamp: 0.0, baseRate: baseRate, volume: volume, seekId: 0, status: .paused))
        
        let audioFeatureTap = extractsAudioFeatures ? MediaPlayerAudioFeatureHooks.makeTap?() : nil
        self.audioFeatureTap = audioFeatureTap
        let statusValue = self.statusValue
        
        let queue = self.queue
        self.contextRef = QueueLocalObject(queue: queue, generate: {
            return MediaPlayerContext(queue: queue, playerStatus: statusValue, engine: engine, userLocation: userLocation, userContentType: userContentType, resourceReference: reference, streamable: streamable, video: video, preferSoftwareDecoding: preferSoftwareDecoding, playAutomatically: playAutomatically, enableSound: enableSound, baseRate: baseRate, volume: volume, fetchAutomatically: fetchAutomatically, playAndRecord: playAndRecord, audioFeatureTap: audioFeatureTap, resourceSize: resourceSize, appliesContentFilter: appliesContentFilter)

        })
        
        let timebasePromise = self.timebasePromise
        self.contextRef.with({ context in
            timebasePromise.set(context.timebasePromise.get())
        })

    }

    public func play() {
        contextRef.with { $0.play() }
    }

    public func playOnceWithSound(playAndRecord: Bool) {
        contextRef.with { $0.playOnceWithSound(playAndRecord: playAndRecord) }
    }

    public func setSoundEnabled(_ value: Bool, playAndRecord: Bool? = nil) {
        contextRef.with { $0.setSoundEnabled(value, playAndRecord: playAndRecord) }
    }

    public func pause() {
        contextRef.with { $0.pause() }
    }

    public func togglePlayPause() {
        contextRef.with { $0.togglePlayPause() }
    }

    public func setVolume(_ volume: Float) {
        contextRef.with { $0.setVolume(volume) }
    }

    public func seek(timestamp: Double, play: Bool? = nil) {
        contextRef.with { $0.seek(timestamp: timestamp, play: play) }
    }

    public func setBaseRate(_ baseRate: Double) {
        contextRef.with { $0.setBaseRate(baseRate) }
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
