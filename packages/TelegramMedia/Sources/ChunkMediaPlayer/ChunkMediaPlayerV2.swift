import LottiePlayer
import Foundation
import SwiftSignalKit
import PlatformServices
import MediaPlayerCore
import TelegramRust

public protocol ChunkMediaPlayerSourceImpl: AnyObject {
    var partsState: Signal<ChunkMediaPlayerPartsState, NoError> { get }
    
    func seek(id: Int, position: Double)
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool)
}

public final class ChunkMediaPlayerV2 {
    public struct MediaDataReaderParams {
        public var appliesContentFilter: Bool
        
        public init(appliesContentFilter: Bool = true) {
            self.appliesContentFilter = appliesContentFilter
        }
    }
    
    private enum TrackKind {
        case video
        case audio
    }

    private enum LoadedPart {
        final class Media {
            let queue: Queue
            let content: ChunkMediaPlayerPart.TempFile
            let mediaType: TrackKind
            let offset: Double
            let ignoreEditList: Bool
            
            private(set) var reader: IsolatedChunkMediaDataReader?
            
            var isFinished: Bool = false
            
            init(queue: Queue, content: ChunkMediaPlayerPart.TempFile, mediaType: TrackKind, offset: Double, ignoreEditList: Bool = false) {
                assert(queue.isCurrent())
                
                self.queue = queue
                self.content = content
                self.mediaType = mediaType
                self.offset = offset
                self.ignoreEditList = ignoreEditList
            }
            
            deinit {
                assert(self.queue.isCurrent())
            }
            
            func load(params: MediaDataReaderParams, updated: @escaping () -> Void) {
                let isVideo = self.mediaType == .video
                let content = self.content
                let ignoreEditList = self.ignoreEditList
                self.reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: isVideo, appliesContentFilter: params.appliesContentFilter, updated: updated) { completion in
                    openIsolatedMedia(path: content.file.path, audio: !isVideo, ignoreEditList: ignoreEditList) { result in
                        completion(result.map { $0 as IsolatedMediaReaderStream })
                    }
                }
            }
        }
        

        final class MediaData {
            let video: Media?
            let audio: Media?
            
            init(video: Media?, audio: Media?) {
                self.video = video
                self.audio = audio
            }
        }
    }

    private final class LoadedPartsMediaData {
        var hasFailed = false
        var ids: [ChunkMediaPlayerPart.Id] = []
        var parts: [ChunkMediaPlayerPart.Id: LoadedPart.MediaData] = [:]
        var notifiedHasSound: Bool = false
        var seekFromMinTimestamp: Double?
        var audioNormalizer: (any PlatformAudioSampleNormalizer)?
        var lastVideoSeekFrame: AnyObject?

        func fail() {
            self.hasFailed = true
            self.parts.removeAll()
            self.ids.removeAll()
            self.lastVideoSeekFrame = nil
            self.audioNormalizer = nil
        }
    }

    private static let sharedDataQueue = Queue(name: "ChunkMediaPlayerV2-DataQueue")
    private let dataQueue: Queue
    private var rules: UInt64 = 0
    private let mediaDataReaderParams: MediaDataReaderParams
    private let onSeeked: (() -> Void)?
    private weak var playerNode: MediaPlayerSurface?

    private let sampleSynchronizer: (any PlatformSampleSynchronizer)?
    private var audioQueue: (any PlatformAudioSampleQueue)?
    private var didNotifySentVideoFrames: Bool = false
    private var parts: [ChunkMediaPlayerPart] = []
    private lazy var loadedPartsMediaData = QueueLocalObject(queue: self.dataQueue, generate: { LoadedPartsMediaData() })
    public var onVideoFrameDimensions: ((CGSize) -> Void)?

    private let statusPromise = ValuePromise<MediaPlayerStatus>()
    public var status: Signal<MediaPlayerStatus, NoError> {
        return self.statusPromise.get()
    }

    public var actionAtEnd: MediaPlayerActionAtEnd = .stop

    private var pendingVideoFramePresentation: PlatformVideoFramePresentation?
    private let renderGeneration = Atomic<Int>(value: 0)
    private let source: ChunkMediaPlayerSourceImpl
    private var partsStateDisposable: Disposable?
    private var sleepObservation: PlatformObservation?
    private var updateTimer: Foundation.Timer?

    public init(
        params: MediaDataReaderParams,
        source: ChunkMediaPlayerSourceImpl,
        enableSound: Bool,
        baseRate: Double = 1.0,
        volume: Float = 1.0,
        onSeeked: (() -> Void)? = nil,
        minimumPlayableDuration: Double = 1.0,
        playerSurface playerNode: MediaPlayerSurface
    ) {
        self.dataQueue = ChunkMediaPlayerV2.sharedDataQueue
        self.mediaDataReaderParams = params
        self.onSeeked = onSeeked
        self.playerNode = playerNode
        self.source = source

        let sampleSynchronizer = makeSampleSynchronizer(playerNode.videoLayer)
        self.sampleSynchronizer = sampleSynchronizer
        sampleSynchronizer?.setRate(0.0, atSeconds: 0.0)
        self.step(TelegramChunkStart, value: minimumPlayableDuration, limit: baseRate, volume: volume, flags: enableSound ? 1 : 0)

        self.sleepObservation = Platform.current.workspace.observe(.willSleep) { [weak self] in
            if Thread.isMainThread {
                self?.step(TelegramChunkSleep)
            } else {
                DispatchQueue.main.async { self?.step(TelegramChunkSleep) }
            }
        }

        self.partsStateDisposable = (self.source.partsState
        |> deliverOnMainQueue).startStrict(next: { [weak self] partsState in
            guard let self, case let .parts(parts) = partsState.content else {
                return
            }
            self.parts = parts
            for part in parts {
                self.step(TelegramChunkPart, id: part.id.hashValue, value: part.startTime, limit: part.endTime)
            }
            let flags = (partsState.duration == nil ? 0 : 1) | (partsState.startNotBefore == nil ? 0 : 2)
            self.step(TelegramChunkParts, value: partsState.duration ?? 0.0, limit: partsState.startNotBefore ?? 0.0, flags: flags)
        })
    }
    
    deinit {
        let _ = self.renderGeneration.swap(-1)
        self.sleepObservation?.cancel()
        self.partsStateDisposable?.dispose()
        self.updateTimer?.invalidate()
        self.audioQueue?.stopRequestingMediaData()
        self.sampleSynchronizer?.shutdown()
        let _ = loom_bridge_free(self.rules)
    }

    public func play() { self.step(TelegramChunkPlay) }
    public func pause() { self.step(TelegramChunkPause) }
    public func togglePlayPause() { self.step(TelegramChunkToggle) }
    public func setBaseRate(_ baseRate: Double) { self.step(TelegramChunkRate, value: baseRate) }

    public func seek(timestamp: Double, play: Bool?) {
        self.step(TelegramChunkSeek, value: timestamp, flags: play.map { $0 ? 3 : 1 } ?? 0)
    }

    public func setVolume(volume: Float) {
        self.step(TelegramChunkVolume, value: Double(volume))
        self.audioQueue?.volume = perceptualAudioGain(for: volume)
    }

    private func step(_ event: TelegramChunkEvent, id: Int = 0, value: Double = 0.0, limit: Double = 0.0, volume: Float = 0.0, flags: Int = 0) {
        guard let sampleSynchronizer else { return }
        var call = TelegramChunkCall(event: event, id: UInt64(bitPattern: Int64(id)), flags: UInt64(flags), value: value, limit: limit, volume: Double(volume), now: 0.0, time: 0.0, rate: 0.0, end: TelegramChunkEndStop)
        var selected: [ChunkMediaPlayerPart] = []
        var endActions: [(() -> Void)?] = []
        while true {
            call.now = PlatformClock.now
            call.time = sampleSynchronizer.currentTimeSeconds
            call.rate = Double(sampleSynchronizer.rate)
            var order = TelegramChunkOrder()
            let result = telegram_chunk_step(self.rules, &call, MemoryLayout<TelegramChunkCall>.size, &order, MemoryLayout<TelegramChunkOrder>.size)
            precondition(result == TELEGRAM_RUST_DONE)
            self.rules = order.player
            call.event = TelegramChunkContinue
            call.flags = 0
            let isOn = order.flags & 1 != 0
            let orderId = Int(order.id)
            switch order.kind {
            case TelegramChunkTimer:
                self.updateTimer?.invalidate()
                self.updateTimer = Foundation.Timer.scheduledTimer(withTimeInterval: isOn ? 1.0 / 60.0 : 1.0 / 5.0, repeats: true, block: { [weak self] _ in
                    self?.step(TelegramChunkTick)
                })
            case TelegramChunkFrameShown:
                let display = sampleSynchronizer.seekFrameDisplay
                if self.pendingVideoFramePresentation?.isReady(at: PlatformClock.now, preventsCapture: self.playerNode?.preventsCapture == true,
                                                               displayedFrame: display?.displayedFrame() ?? (false, nil),
                                                               isReadyForDisplay: display?.isReadyForDisplay() ?? true) == true {
                    self.pendingVideoFramePresentation = nil
                    call.flags = 1
                }
            case TelegramChunkAttachSound:
                self.audioQueue = sampleSynchronizer.attachAudio(muted: false, volume: perceptualAudioGain(for: Float(order.volume)))
                if self.audioQueue != nil {
                    self.loadedPartsMediaData.with { $0.audioNormalizer = nil }
                    call.flags = 1
                }
            case TelegramChunkDetachSound:
                if let audioQueue = self.audioQueue {
                    self.audioQueue = nil
                    sampleSynchronizer.detachAudio(audioQueue)
                    self.loadedPartsMediaData.with { $0.audioNormalizer = nil }
                }
            case TelegramChunkReport:
                self.source.updatePlaybackState(seekTimestamp: order.since, position: order.time, isPlaying: isOn)
            case TelegramChunkSetRate:
                sampleSynchronizer.setRate(Float(order.rate), atSeconds: isOn ? order.time : nil)
            case TelegramChunkReader:
                selected.append(self.parts[orderId])
            case TelegramChunkLoad:
                self.updatePartReaders(selected, isSoundEnabled: isOn)
                selected.removeAll()
            case TelegramChunkRequestVideo:
                self.requestVideo(sampleSynchronizer.videoQueue, seekId: orderId, videoSeekTimestamp: isOn ? order.time : nil)
            case TelegramChunkRequestSound:
                self.requestSound(seekId: orderId)
            case TelegramChunkStatus:
                let status: MediaPlayerPlaybackStatus = order.flags & 2 != 0 ? .buffering(initial: false, whilePlaying: isOn) : isOn ? .playing : .paused
                self.statusPromise.set(MediaPlayerStatus(generationTimestamp: order.since, duration: order.duration, dimensions: .zero, timestamp: order.time, baseRate: order.rate, volume: Float(order.volume), seekId: orderId, status: status))
            case TelegramChunkSeeked:
                self.onSeeked?()
            case TelegramChunkEndReached:
                switch self.actionAtEnd {
                case .stop:
                    call.end = TelegramChunkEndStop
                    endActions.append(nil)
                case let .action(f):
                    call.end = TelegramChunkEndAct
                    endActions.append(f)
                case let .loop(f):
                    call.end = TelegramChunkEndLoop
                    endActions.append(f)
                case let .loopDisablingSound(f):
                    call.end = TelegramChunkEndLoopWithoutSound
                    endActions.append(f)
                }
            case TelegramChunkEndAction:
                endActions.removeLast()?()
            case TelegramChunkHalt:
                let _ = self.renderGeneration.swap(orderId)
                self.pendingVideoFramePresentation = nil
                sampleSynchronizer.setRate(0.0, atSeconds: nil)
                sampleSynchronizer.videoQueue.stopRequestingMediaData()
                sampleSynchronizer.videoQueue.flush()
                self.audioQueue?.stopRequestingMediaData()
                self.audioQueue?.flush()
                sampleSynchronizer.setRate(0.0, atSeconds: order.time)
            case TelegramChunkSeekSource:
                self.source.seek(id: orderId, position: order.time)
            case TelegramChunkReload:
                let timestamp = order.time
                self.loadedPartsMediaData.with { [weak self] loadedPartsMediaData in
                    loadedPartsMediaData.parts.removeAll()
                    loadedPartsMediaData.seekFromMinTimestamp = timestamp
                    loadedPartsMediaData.audioNormalizer = nil
                    loadedPartsMediaData.lastVideoSeekFrame = nil
                    Queue.mainQueue().async { self?.step(TelegramChunkSettled, id: orderId) }
                }
            case TelegramChunkFrameSent:
                self.notifySentVideoFrames()
            case TelegramChunkFail:
                let _ = self.renderGeneration.swap(orderId)
                self.pendingVideoFramePresentation = nil
                sampleSynchronizer.setRate(0.0, atSeconds: nil)
                sampleSynchronizer.videoQueue.stopRequestingMediaData()
                sampleSynchronizer.videoQueue.flushAndRemoveImage()
                self.audioQueue?.stopRequestingMediaData()
                self.audioQueue?.flush()
                self.partsStateDisposable?.dispose()
                self.partsStateDisposable = nil
                self.updateTimer?.invalidate()
                self.updateTimer = nil
                self.loadedPartsMediaData.with { $0.fail() }
            default:
                return
            }
        }
    }

    private func updatePartReaders(_ loadedParts: [ChunkMediaPlayerPart], isSoundEnabled: Bool) {
        let mediaDataReaderParams = self.mediaDataReaderParams
        let dataQueue = self.dataQueue
        self.loadedPartsMediaData.with { [weak self] loadedPartsMediaData in
            guard !loadedPartsMediaData.hasFailed else { return }
            loadedPartsMediaData.ids = loadedParts.map(\.id)

            for part in loadedParts {
                let ignoreAudioEditList = part.content.ignoreAudioEditList
                if let loadedPart = loadedPartsMediaData.parts[part.id] {
                    if loadedPart.audio != nil, !isSoundEnabled {
                        loadedPartsMediaData.parts[part.id] = LoadedPart.MediaData(
                            video: loadedPart.video,
                            audio: nil
                        )
                    }
                } else {
                    let video = LoadedPart.Media(
                        queue: dataQueue,
                        content: part.content,
                        mediaType: .video,
                        offset: part.offsetTime
                    )
                    video.load(params: mediaDataReaderParams, updated: { [weak self] in self?.mediaDataAvailable() })

                    var audio: LoadedPart.Media?
                    if isSoundEnabled {
                        let media = LoadedPart.Media(
                            queue: dataQueue,
                            content: part.content,
                            mediaType: .audio,
                            offset: part.offsetTime,
                            ignoreEditList: ignoreAudioEditList
                        )
                        media.load(params: mediaDataReaderParams, updated: { [weak self] in self?.mediaDataAvailable() })
                        audio = media.reader != nil ? media : nil
                    }

                    loadedPartsMediaData.parts[part.id] = LoadedPart.MediaData(
                        video: video,
                        audio: audio
                    )
                }
            }

            loadedPartsMediaData.parts = loadedPartsMediaData.parts.filter { loadedPartsMediaData.ids.contains($0.key) }

            if isSoundEnabled, !loadedPartsMediaData.notifiedHasSound, let part = loadedPartsMediaData.parts.values.first,
               part.audio?.reader?.isOpening != true {
                loadedPartsMediaData.notifiedHasSound = true
                let hasSound = part.audio?.reader?.hasAudio == true
                Queue.mainQueue().async {
                    self?.step(TelegramChunkSoundFound, flags: hasSound ? 1 : 0)
                }
            }
        }
    }

    private func mediaDataAvailable() {
        Queue.mainQueue().async { [weak self] in self?.step(TelegramChunkDataAvailable) }
    }

    private func requestVideo(_ videoTarget: any PlatformSampleQueue, seekId: Int, videoSeekTimestamp: Double?) {
        let loadedPartsMediaData = self.loadedPartsMediaData
        let renderGeneration = self.renderGeneration
        let didNotifySentVideoFrames = self.didNotifySentVideoFrames
        let reportsDimensions = self.onVideoFrameDimensions != nil
        videoTarget.stopRequestingMediaData()
        videoTarget.requestMediaDataWhenReady(on: self.dataQueue.queue, using: { [weak self] in
            if let loadedPartsMediaData = loadedPartsMediaData.unsafeGet() {
                let bufferFillResult = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: videoTarget, loadedPartsMediaData: loadedPartsMediaData, isVideo: true, videoSeekTimestamp: videoSeekTimestamp, generation: renderGeneration, expectedGeneration: seekId, reportsDimensions: reportsDimensions)
                guard renderGeneration.with({ $0 == seekId }) else {
                    return
                }
                if bufferFillResult.failed {
                    videoTarget.stopRequestingMediaData()
                    Queue.mainQueue().async { [weak self] in self?.step(TelegramChunkFailed, id: seekId) }
                    return
                }
                let needsRearm = bufferFillResult.bufferIsReadyForMoreData
                let seekFrame = bufferFillResult.seekFrame
                if needsRearm {
                    videoTarget.stopRequestingMediaData()
                }
                if needsRearm || seekFrame != nil || bufferFillResult.dimensions != nil {
                    let didEnqueue = bufferFillResult.didEnqueue
                    let dimensions = bufferFillResult.dimensions
                    Queue.mainQueue().async {
                        guard let self, renderGeneration.with({ $0 == seekId }) else {
                            return
                        }
                        if let dimensions {
                            self.onVideoFrameDimensions?(dimensions)
                        }
                        if let seekFrame {
                            if reportsDimensions, dimensions == nil {
                                self.onVideoFrameDimensions?(Self.presentationDimensions(seekFrame))
                            }
                            self.presentVideoSeekFrame(seekFrame, on: videoTarget, seekId: seekId)
                        } else if needsRearm {
                            self.step(TelegramChunkVideoStarved, flags: didEnqueue ? 1 : 0)
                        }
                    }
                }
                if !didNotifySentVideoFrames && bufferFillResult.didEnqueue {
                    Queue.mainQueue().async {
                        guard let self, renderGeneration.with({ $0 == seekId }) else {
                            return
                        }
                        self.notifySentVideoFrames()
                    }
                }
            }
        })
    }

    private func requestSound(seekId: Int) {
        guard let audioTarget = self.audioQueue else { return }
        let loadedPartsMediaData = self.loadedPartsMediaData
        let renderGeneration = self.renderGeneration
        audioTarget.stopRequestingMediaData()
        audioTarget.requestMediaDataWhenReady(on: self.dataQueue.queue, using: { [weak self] in
            if let loadedPartsMediaData = loadedPartsMediaData.unsafeGet() {
                let bufferFillResult = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: audioTarget, loadedPartsMediaData: loadedPartsMediaData, isVideo: false, videoSeekTimestamp: nil, generation: renderGeneration, expectedGeneration: seekId)
                guard renderGeneration.with({ $0 == seekId }) else {
                    return
                }
                if bufferFillResult.failed {
                    audioTarget.stopRequestingMediaData()
                    Queue.mainQueue().async { [weak self] in self?.step(TelegramChunkFailed, id: seekId) }
                    return
                }
                if bufferFillResult.bufferIsReadyForMoreData {
                    audioTarget.stopRequestingMediaData()
                    let didEnqueue = bufferFillResult.didEnqueue
                    Queue.mainQueue().async {
                        guard let self, renderGeneration.with({ $0 == seekId }) else {
                            return
                        }
                        self.step(TelegramChunkAudioStarved, flags: didEnqueue ? 1 : 0)
                    }
                }
            }
        })
    }

    private func presentVideoSeekFrame(_ sampleBuffer: AnyObject, on target: any PlatformSampleQueue, seekId: Int) {
        let display = self.sampleSynchronizer?.seekFrameDisplay
        let presentation = self.renderGeneration.with { generation -> PlatformVideoFramePresentation? in
            guard generation == seekId else { return nil }
            let frameID: UInt32?
            if let display {
                frameID = display.enqueue(sampleBuffer)
            } else {
                target.enqueue(sampleBuffer)
                frameID = nil
            }
            return PlatformVideoFramePresentation(frameID: frameID, enqueuedAt: PlatformClock.now)
        }
        guard let presentation else { return }
        self.pendingVideoFramePresentation = presentation
        self.step(TelegramChunkFramePresented)
    }

    private func notifySentVideoFrames() {
        guard !self.didNotifySentVideoFrames else { return }
        self.didNotifySentVideoFrames = true
        if #available(macOS 14.4, *) { return }
        self.playerNode?.hasSentFramesToDisplay?()
    }

    private static func sampleBufferForImmediateDisplay(_ sampleBuffer: AnyObject) -> AnyObject? {
        sampleBuffers?.sampleForImmediateDisplay(sampleBuffer)
    }

    static func isPreroll(_ sample: AnyObject, before minimumTimestamp: Double?, seekingVideo: Bool) -> Bool {
        sampleBuffers?.isVideoPreroll(sample, before: minimumTimestamp, seekingVideo: seekingVideo) ?? false
    }

    static func audioAfterSeek(_ sample: AnyObject, from minimumTimestamp: Double?) -> AnyObject? {
        guard let buffers = sampleBuffers else { return minimumTimestamp == nil ? sample : nil }
        return buffers.audioSampleAfterSeek(sample, from: minimumTimestamp)
    }

    private static func presentationDimensions(_ sample: AnyObject) -> CGSize {
        sampleBuffers?.videoPresentationDimensions(sample) ?? .zero
    }

    private static func fillRendererBuffer(bufferTarget: any PlatformSampleQueue, loadedPartsMediaData: LoadedPartsMediaData, isVideo: Bool, videoSeekTimestamp: Double?, generation: Atomic<Int>, expectedGeneration: Int, reportsDimensions: Bool = false) -> (bufferIsReadyForMoreData: Bool, didEnqueue: Bool, seekFrame: AnyObject?, failed: Bool, dimensions: CGSize?) {
        var result = (bufferIsReadyForMoreData: true, didEnqueue: false, seekFrame: Optional<AnyObject>.none, failed: loadedPartsMediaData.hasFailed, dimensions: Optional<CGSize>.none)
        guard !result.failed else { return result }
        func enqueue(_ sampleBuffer: AnyObject) -> Bool {
            return generation.with { current in
                guard current == expectedGeneration else {
                    return false
                }
                bufferTarget.enqueue(sampleBuffer)
                return true
            }
        }

        while generation.with({ $0 == expectedGeneration }) {
            guard bufferTarget.isReadyForMoreMediaData else {
                result.bufferIsReadyForMoreData = false
                break
            }
            var selectedMedia: LoadedPart.Media?
            var hasFinishedMedia = false
            for id in loadedPartsMediaData.ids {
                guard let part = loadedPartsMediaData.parts[id], let media = isVideo ? part.video : part.audio else {
                    continue
                }
                hasFinishedMedia = hasFinishedMedia || media.isFinished
                if !media.isFinished, media.reader != nil {
                    selectedMedia = media
                    break
                }
            }
            guard let media = selectedMedia, let reader = media.reader else {
                if isVideo, videoSeekTimestamp != nil, hasFinishedMedia {
                    if let last = loadedPartsMediaData.lastVideoSeekFrame {
                        result.seekFrame = sampleBufferForImmediateDisplay(last)
                    }
                    loadedPartsMediaData.lastVideoSeekFrame = nil
                }
                break
            }
            switch reader.readSampleBuffer() {
            case let .frame(originalSample):
                var sample: AnyObject = originalSample
                if media.offset != 0.0, let shifted = sampleBuffers?.sampleShifted(sample, bySeconds: media.offset) {
                    sample = shifted
                }
                let minimumTimestamp = loadedPartsMediaData.seekFromMinTimestamp ?? videoSeekTimestamp
                let isPreroll = isVideo && Self.isPreroll(sample, before: minimumTimestamp, seekingVideo: videoSeekTimestamp != nil)
                if isPreroll {
                    if videoSeekTimestamp != nil, sampleBuffers?.hasVideoImageBuffer(sample) == true {
                        loadedPartsMediaData.lastVideoSeekFrame = sample
                        continue
                    }
                    if let marked = sampleBuffers?.sampleMarkedDoNotDisplay(sample) {
                        sample = marked
                    }
                }
                if reportsDimensions, !isPreroll, result.dimensions == nil {
                    result.dimensions = Self.presentationDimensions(sample)
                }
                if isVideo, videoSeekTimestamp != nil, !isPreroll {
                    result.seekFrame = sampleBufferForImmediateDisplay(sample)
                    loadedPartsMediaData.lastVideoSeekFrame = nil
                    return result
                }
                if !isVideo {
                    guard let audio = Self.audioAfterSeek(sample, from: minimumTimestamp) else { continue }
                    if let buffers = sampleBuffers {
                        let normalizer = loadedPartsMediaData.audioNormalizer ?? buffers.makeAudioNormalizer()
                        loadedPartsMediaData.audioNormalizer = normalizer
                        sample = normalizer.normalize(audio)
                    } else {
                        sample = audio
                    }
                }
                guard enqueue(sample) else {
                    return result
                }
                result.didEnqueue = true
                if isVideo && !isPreroll {
                    loadedPartsMediaData.lastVideoSeekFrame = nil
                }
            case .waitingForMoreData:
                return result
            case .endOfStream:
                media.isFinished = true
            case .error:
                loadedPartsMediaData.fail()
                result.failed = true
                return result
            }
        }
        return result
    }
}
