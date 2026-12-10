import LottiePlayer
import Foundation
import AVFoundation
import TelegramCore
import SwiftSignalKit
import Postbox
import VideoToolbox
import IOSurface
import TelegramMediaPlayer
import MediaPlayerCore
import TelegramMediaResources
import MediaDecodeXPC

public let internal_isHardwareAv1Supported: Bool = {
    let value = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    return value
}()

public struct ChunkMediaPlayerVideoGeometry: Equatable {
    let rotationAngle: Double
    let dimensions: CGSize

    var aspect: Double {
        return dimensions.width / dimensions.height
    }

    var displayDimensions: CGSize {
        let size = dimensions.applying(CGAffineTransform(rotationAngle: rotationAngle))
        return CGSize(width: abs(size.width).rounded(), height: abs(size.height).rounded())
    }
}

public protocol ChunkMediaPlayerSourceImpl: AnyObject {
    var partsState: Signal<ChunkMediaPlayerPartsState, NoError> { get }
    var videoGeometry: ChunkMediaPlayerVideoGeometry? { get }
    
    func seek(id: Int, position: Double)
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool)
}

public extension ChunkMediaPlayerSourceImpl {
    var videoGeometry: ChunkMediaPlayerVideoGeometry? {
        return nil
    }
}

private final class ChunkMediaPlayerExternalSourceImpl: ChunkMediaPlayerSourceImpl {
    let partsState: Signal<ChunkMediaPlayerPartsState, NoError>
    
    init(partsState: Signal<ChunkMediaPlayerPartsState, NoError>) {
        self.partsState = partsState
    }
    
    func seek(id: Int, position: Double) {
    }
    
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) {
    }
}

public final class ChunkMediaPlayerV2: ChunkMediaPlayer {
    public enum SourceDescription {
        public final class ResourceDescription {
            public let postbox: Postbox
            public let size: Int64
            public let reference: MediaResourceReference
            public let userLocation: MediaResourceUserLocation
            public let userContentType: MediaResourceUserContentType
            public let statsCategory: MediaResourceStatsCategory
            public let fetchAutomatically: Bool
            
            public init(postbox: Postbox, size: Int64, reference: MediaResourceReference, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, statsCategory: MediaResourceStatsCategory, fetchAutomatically: Bool) {
                self.postbox = postbox
                self.size = size
                self.reference = reference
                self.userLocation = userLocation
                self.userContentType = userContentType
                self.statsCategory = statsCategory
                self.fetchAutomatically = fetchAutomatically
            }
        }
        
        case externalParts(Signal<ChunkMediaPlayerPartsState, NoError>)
        case directFetch(ResourceDescription)
        case custom(ChunkMediaPlayerSourceImpl)
    }
    
    public struct MediaDataReaderParams {
        public var useV2Reader: Bool
        public var appliesContentFilter: Bool
        
        public init(useV2Reader: Bool, appliesContentFilter: Bool = true) {
            self.useV2Reader = useV2Reader
            self.appliesContentFilter = appliesContentFilter
        }
    }
    
    private final class LoadedPart {
        enum Content {
            case tempFile(ChunkMediaPlayerPart.TempFile)
            case directStream(ChunkMediaPlayerPartsState.DirectReader.Stream)
        }
        
        final class Media {
            let queue: Queue
            let content: Content
            let mediaType: AVMediaType
            let codecName: String?
            let offset: Double
            let ignoreEditList: Bool
            
            private(set) var reader: MediaDataReader?
            private var input: IsolatedChunkMediaInput?
            
            var didBeginReading: Bool = false
            var isFinished: Bool = false
            
            init(queue: Queue, content: Content, mediaType: AVMediaType, codecName: String?, offset: Double, ignoreEditList: Bool = false) {
                assert(queue.isCurrent())
                
                self.queue = queue
                self.content = content
                self.mediaType = mediaType
                self.codecName = codecName
                self.offset = offset
                self.ignoreEditList = ignoreEditList
            }
            
            deinit {
                assert(self.queue.isCurrent())
                input?.cancel()
            }
            
            func load(params: MediaDataReaderParams, startAt: Double = 0, updated: @escaping () -> Void) {
                let isVideo = self.mediaType == .video
                let content = self.content
                let ignoreEditList = self.ignoreEditList
                let input: IsolatedChunkMediaInput?
                switch content {
                case .tempFile: input = nil
                case let .directStream(stream):
                    input = IsolatedChunkMediaInput(mediaBox: stream.mediaBox, resource: stream.resource, size: stream.size)
                }
                self.input = input
                self.reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: isVideo, startAt: startAt, appliesContentFilter: params.appliesContentFilter, updated: updated) { completion in
                    let receive: (Result<MediaDecodeStream, MediaDecodeError>) -> Void = { result in
                        completion(result.map { $0 as IsolatedMediaReaderStream })
                    }
                    if let input {
                        MediaDecodeClient.shared.open(input: input, size: input.size, identity: input.identity, audio: !isVideo, ignoreEditList: ignoreEditList, completion: receive)
                    } else if case let .tempFile(tempFile) = content {
                        openIsolatedMedia(path: tempFile.file.path, audio: !isVideo, ignoreEditList: ignoreEditList, completion: receive)
                    }
                }
            }
            
            func update(content: Content) {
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
        
        let part: ChunkMediaPlayerPart
        
        init(part: ChunkMediaPlayerPart) {
            self.part = part
        }
    }

    private struct AudioBufferTimingState {
        var sampleRate: CMTimeScale
        var anchorPts: CMTime
        var nextSampleOffset: Int64
    }
    
    private final class LoadedPartsMediaData {
        var hasFailed = false
        var ids: [ChunkMediaPlayerPart.Id] = []
        var parts: [ChunkMediaPlayerPart.Id: LoadedPart.MediaData] = [:]
        var directMediaData: LoadedPart.MediaData?
        var directReaderId: Double?
        var notifiedHasSound: Bool = false
        var seekFromMinTimestamp: Double?
        var audioBufferTimingState: AudioBufferTimingState?
        var lastVideoSeekFrame: CMSampleBuffer?
    }
    
    private static let sharedDataQueue = Queue(name: "ChunkMediaPlayerV2-DataQueue")
    private let dataQueue: Queue
    private var isolatedDirectPlayer: MediaPlayer?
    
    private let mediaDataReaderParams: MediaDataReaderParams
    private let onSeeked: (() -> Void)?
    private weak var playerNode: MediaPlayerSurface?
    
    private let renderSynchronizer: AVSampleBufferRenderSynchronizer
    private var videoRenderer: AVSampleBufferDisplayLayer
    private var audioRenderer: AVSampleBufferAudioRenderer?
    
    private var didNotifySentVideoFrames: Bool = false
    
    private var partsState = ChunkMediaPlayerPartsState(duration: nil, content: .parts([]))
    private var loadedParts: [LoadedPart] = []
    private var loadedPartsMediaData: QueueLocalObject<LoadedPartsMediaData>
    private var hasSound: Bool = false
    private var videoDimensions: CGSize = .zero
    public var onVideoFrameDimensions: ((CGSize) -> Void)?
    
    private var lastEmittedStatus: MediaPlayerStatus?
    private var lastStatusEmitTimestamp: Double = 0.0
    private let statusPromise = ValuePromise<MediaPlayerStatus>()
    public var status: Signal<MediaPlayerStatus, NoError> {
        return isolatedDirectPlayer?.status ?? self.statusPromise.get()
    }

    public var actionAtEnd: ChunkMediaPlayerActionAtEnd = .stop {
        didSet {
            guard let player = isolatedDirectPlayer else { return }
            switch actionAtEnd {
            case .stop: player.actionAtEnd = .stop
            case let .loop(action): player.actionAtEnd = .loop(action)
            case let .action(action): player.actionAtEnd = .action(action)
            case let .loopDisablingSound(action): player.actionAtEnd = .loopDisablingSound(action)
            }
        }
    }

    // A position this close to the duration counts as the end. HLS needs the slack: its chunks do not
    // always line up with the declared duration.
    private static let endTolerance: Double = 0.1
    
    private var didSeekOnce: Bool = false
    private var hasFailed = false
    private var isPlaying: Bool = false
    private var baseRate: Double = 1.0
    private var isSoundEnabled: Bool
    private var isMuted: Bool
    private var volume: Float

    private var seekId: Int = 0
    private var seekTimestamp: Double = 0.0
    private var pendingSeekTimestamp: Double?
    private var pendingVideoFrameTimestamp: Double?
    private var pendingVideoFramePresentation: (surfaceId: IOSurfaceID?, enqueuedAt: Double)?
    private let renderGeneration = Atomic<Int>(value: 0)
    private var pendingContinuePlaybackAfterSeekToTimestamp: Double?
    private var shouldNotifySeeked: Bool = false
    private var stoppedAtEnd: Bool = false
    private var bufferingStartTime: Double?
    
    private var renderSynchronizerRate: Double = 0.0
    private var renderSynchronizerRateReapplyNotBefore: Double = 0.0
    private var videoIsRequestingMediaData: Bool = false
    private var audioIsRequestingMediaData: Bool = false
    private var videoRearmNotBefore: Double = 0.0
    private var audioRearmNotBefore: Double = 0.0
    private var videoStarvationBackoff: Double = 0.0
    private var audioStarvationBackoff: Double = 0.0

    private let source: ChunkMediaPlayerSourceImpl
    private let minimumPlayableDuration: Double
    private var didSetSourceSeek: Bool = false
    private var partsStateDisposable: Disposable?
    private var updateTimer: Foundation.Timer?
    private var updateTimerIsFast: Bool = false
    
    public convenience init(
        params: MediaDataReaderParams,
        source: SourceDescription,
        video: Bool,
        playAutomatically: Bool = false,
        enableSound: Bool,
        baseRate: Double = 1.0,
        volume: Float = 1.0,
        playAndRecord: Bool = false,
        soundMuted: Bool = false,
        ambient: Bool = false,
        mixWithOthers: Bool = false,
        keepAudioSessionWhilePaused: Bool = false,
        continuePlayingWithoutSoundOnLostAudioSession: Bool = false,
        isAudioVideoMessage: Bool = false,
        onSeeked: (() -> Void)? = nil,
        minimumPlayableDuration: Double = 1.0,
        playerNode: MediaPlayerView
    ) {
        self.init(params: params, source: source, video: video, playAutomatically: playAutomatically, enableSound: enableSound, baseRate: baseRate, volume: volume, playAndRecord: playAndRecord, soundMuted: soundMuted, ambient: ambient, mixWithOthers: mixWithOthers, keepAudioSessionWhilePaused: keepAudioSessionWhilePaused, continuePlayingWithoutSoundOnLostAudioSession: continuePlayingWithoutSoundOnLostAudioSession, isAudioVideoMessage: isAudioVideoMessage, onSeeked: onSeeked, minimumPlayableDuration: minimumPlayableDuration, playerSurface: playerNode.surface)
    }

    public init(
        params: MediaDataReaderParams,
        source: SourceDescription,
        video: Bool,
        playAutomatically: Bool = false,
        enableSound: Bool,
        baseRate: Double = 1.0,
        volume: Float = 1.0,
        playAndRecord: Bool = false,
        soundMuted: Bool = false,
        ambient: Bool = false,
        mixWithOthers: Bool = false,
        keepAudioSessionWhilePaused: Bool = false,
        continuePlayingWithoutSoundOnLostAudioSession: Bool = false,
        isAudioVideoMessage: Bool = false,
        onSeeked: (() -> Void)? = nil,
        minimumPlayableDuration: Double = 1.0,
        playerSurface playerNode: MediaPlayerSurface
    ) {
        self.dataQueue = ChunkMediaPlayerV2.sharedDataQueue
        
        self.mediaDataReaderParams = params
        self.onSeeked = onSeeked
        self.minimumPlayableDuration = minimumPlayableDuration
        self.playerNode = playerNode
        
        self.loadedPartsMediaData = QueueLocalObject(queue: self.dataQueue, generate: {
            return LoadedPartsMediaData()
        })
        
        self.isSoundEnabled = enableSound
        self.isMuted = soundMuted
        self.volume = volume
        self.baseRate = baseRate

        self.renderSynchronizer = AVSampleBufferRenderSynchronizer()
        self.renderSynchronizer.setRate(0.0, time: CMTime(seconds: 0.0, preferredTimescale: 44000))
        
        if playerNode.videoLayer == nil {
            assertionFailure()
        }
        self.videoRenderer = playerNode.videoLayer ?? AVSampleBufferDisplayLayer()
        
        switch source {
        case let .externalParts(partsState):
            self.source = ChunkMediaPlayerExternalSourceImpl(partsState: partsState)
        case let .directFetch(resource):
            self.source = ChunkMediaPlayerExternalSourceImpl(partsState: .never())
            let player = MediaPlayer(postbox: resource.postbox, userLocation: resource.userLocation, userContentType: resource.userContentType, reference: resource.reference, streamable: true, video: video, preferSoftwareDecoding: false, playAutomatically: playAutomatically, enableSound: enableSound, baseRate: baseRate, volume: soundMuted ? 0 : volume, fetchAutomatically: resource.fetchAutomatically, playAndRecord: playAndRecord, keepAudioSessionWhilePaused: keepAudioSessionWhilePaused, isolateDecoder: true, resourceSize: resource.size)
            self.isolatedDirectPlayer = player
            player.attachPlayerSurface(playerNode)
        case let .custom(source):
            self.source = source
        }
        
        guard isolatedDirectPlayer == nil else { return }
        self.updateTimerState()

        self.partsStateDisposable = (self.source.partsState
        |> deliverOnMainQueue).startStrict(next: { [weak self] partsState in
            guard let self else {
                return
            }
            self.partsState = partsState
            if let geometry = self.source.videoGeometry {
                self.videoDimensions = geometry.displayDimensions
                self.playerNode?.setVideoGeometry(rotationAngle: geometry.rotationAngle, aspect: geometry.aspect)
            }
            self.resetMediaDataStarvation()
            self.updateInternalState()
        })
        
        if #available(macOS 14.0, *) {
            self.renderSynchronizer.addRenderer(self.videoRenderer.sampleBufferRenderer)
        } else {
            self.renderSynchronizer.addRenderer(self.videoRenderer)
        }
    }
    
    deinit {
        let _ = self.renderGeneration.swap(-1)
        self.partsStateDisposable?.dispose()
        self.updateTimer?.invalidate()
        
        if #available(macOS 14.0, *) {
            self.videoRenderer.sampleBufferRenderer.stopRequestingMediaData()
        } else {
            self.videoRenderer.stopRequestingMediaData()
        }
        
        // Conservatively release AVSampleBufferDisplayLayer reference on main thread to prevent deadlock
        let videoRenderer = self.videoRenderer
        Queue.mainQueue().after(1.0, {
            let _ = videoRenderer.masksToBounds
        })
        
        if let audioRenderer = self.audioRenderer {
            audioRenderer.stopRequestingMediaData()
        }
    }
    
    private func synchronizerCurrentTime() -> CMTime {
        if #available(macOS 10.14, *) {
            return self.renderSynchronizer.currentTime()
        } else {
            return CMTimebaseGetTime(self.renderSynchronizer.timebase)
        }
    }

    public func setVolume(volume: Float) {
        self.volume = volume
        if let player = isolatedDirectPlayer { player.setVolume(isMuted ? 0 : volume); return }
        self.audioRenderer?.volume = perceptualAudioGain(for: volume)
    }

    private func updateTimerState() {
        guard isolatedDirectPlayer == nil, !hasFailed else { return }
        let isFast = self.isPlaying || self.pendingSeekTimestamp != nil || self.pendingVideoFrameTimestamp != nil || !self.didSeekOnce
        if isFast == self.updateTimerIsFast, self.updateTimer != nil {
            return
        }
        self.updateTimerIsFast = isFast
        self.updateTimer?.invalidate()
        self.updateTimer = Foundation.Timer.scheduledTimer(withTimeInterval: isFast ? 1.0 / 60.0 : 1.0 / 5.0, repeats: true, block: { [weak self] _ in
            guard let self else {
                return
            }
            self.updateInternalState()
        })
    }

    private func updateInternalState() {
        guard isolatedDirectPlayer == nil, !hasFailed else { return }
        defer {
            self.updateTimerState()
        }

        if let presentation = self.pendingVideoFramePresentation {
            let elapsed = CACurrentMediaTime() - presentation.enqueuedAt
            let isReady: Bool
            if elapsed >= 0.25 {
                isReady = true
            } else if #available(macOS 14.4, *), let surfaceId = presentation.surfaceId, self.playerNode?.preventsCapture != true {
                let displayedSurface = self.videoRenderer.sampleBufferRenderer.displayedPixelBuffer().flatMap { CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }
                isReady = displayedSurface.map { IOSurfaceGetID($0) } == surfaceId
            } else if #available(macOS 14.4, *) {
                isReady = elapsed >= 1.0 / 30.0 && self.videoRenderer.isReadyForDisplay
            } else {
                isReady = elapsed >= 1.0 / 30.0
            }
            if isReady {
                self.pendingVideoFrameTimestamp = nil
                self.pendingVideoFramePresentation = nil
                self.videoIsRequestingMediaData = false
                self.resetMediaDataStarvation()
            }
        }

        if self.isSoundEnabled && self.hasSound {
            if self.audioRenderer == nil {
                let audioRenderer: AVSampleBufferAudioRenderer? = AVSampleBufferAudioRenderer()
                if let audioRenderer {
                    audioRenderer.isMuted = self.isMuted
                    audioRenderer.volume = perceptualAudioGain(for: self.volume)
                    self.audioRenderer = audioRenderer
                    self.renderSynchronizer.addRenderer(audioRenderer)
                    self.loadedPartsMediaData.with { loadedPartsMediaData in
                        loadedPartsMediaData.audioBufferTimingState = nil
                    }
                    self.resetMediaDataStarvation()
                } else {
                    self.hasSound = false
                }
            }
        } else {
            if let audioRenderer = self.audioRenderer {
                self.audioRenderer = nil
                audioRenderer.stopRequestingMediaData()
                self.audioIsRequestingMediaData = false
                self.renderSynchronizer.removeRenderer(audioRenderer, at: .invalid)
                self.loadedPartsMediaData.with { loadedPartsMediaData in
                    loadedPartsMediaData.audioBufferTimingState = nil
                }
                self.resetMediaDataStarvation()
            }
        }
        
        if !self.didSeekOnce {
            self.didSeekOnce = true
            self.seek(timestamp: 0.0, play: nil)
            return
        }
        
        let timestamp: CMTime
        if let pendingSeekTimestamp = self.pendingSeekTimestamp {
            timestamp = CMTimeMakeWithSeconds(pendingSeekTimestamp, preferredTimescale: 44000)
        } else {
            timestamp = self.synchronizerCurrentTime()
        }
        let rawTimestampSeconds = timestamp.seconds
        let timestampSeconds = rawTimestampSeconds.isFinite ? rawTimestampSeconds : 0.0

        self.source.updatePlaybackState(
            seekTimestamp: self.seekTimestamp,
            position: timestampSeconds,
            isPlaying: self.isPlaying
        )
        
        var duration: Double = 0.0
        if let partsStateDuration = self.partsState.duration {
            duration = partsStateDuration
        }
        if !duration.isFinite {
            duration = 0.0
        }

        let isBuffering: Bool
        
        let mediaDataReaderParams = self.mediaDataReaderParams
        
        switch self.partsState.content {
        case let .parts(unsortedPartsStateParts):
            let partsStateParts = unsortedPartsStateParts.sorted(by: { $0.startTime < $1.startTime })
            var validParts: [ChunkMediaPlayerPart] = []
            var minStartTime: Double = 0.0
            for i in 0 ..< partsStateParts.count {
                let part = partsStateParts[i]
                
                let partStartTime = max(minStartTime, part.startTime)
                let partEndTime = max(partStartTime, part.endTime)
                if partStartTime >= partEndTime {
                    continue
                }
                
                var partMatches = false
                if timestampSeconds >= partStartTime - 0.5 && timestampSeconds < partEndTime + 0.5 {
                    partMatches = true
                }
                
                if partMatches {
                    validParts.append(ChunkMediaPlayerPart(
                        startTime: part.startTime,
                        clippedStartTime: partStartTime == part.startTime ? nil : partStartTime,
                        endTime: part.endTime,
                        content: part.content,
                        codecName: part.codecName,
                        offsetTime: part.offsetTime
                    ))
                    minStartTime = max(minStartTime, partEndTime)
                }
            }
            
            if let lastValidPart = validParts.last, self.isPlaying {
                for i in 0 ..< partsStateParts.count {
                    let part = partsStateParts[i]
                    
                    let partStartTime = max(minStartTime, part.startTime)
                    let partEndTime = max(partStartTime, part.endTime)
                    if partStartTime >= partEndTime {
                        continue
                    }
                    
                    if lastValidPart !== part && partStartTime > (lastValidPart.clippedStartTime ?? lastValidPart.startTime) && partStartTime <= lastValidPart.endTime + 0.5 {
                        validParts.append(ChunkMediaPlayerPart(
                            startTime: part.startTime,
                            clippedStartTime: partStartTime == part.startTime ? nil : partStartTime,
                            endTime: part.endTime,
                            content: part.content,
                            codecName: part.codecName,
                            offsetTime: part.offsetTime
                        ))
                        minStartTime = max(minStartTime, partEndTime)
                        break
                    }
                }
            }
            
            if validParts.isEmpty, let pendingContinuePlaybackAfterSeekToTimestamp = self.pendingContinuePlaybackAfterSeekToTimestamp {
                for part in partsStateParts {
                    if pendingContinuePlaybackAfterSeekToTimestamp >= part.startTime - 0.2 && pendingContinuePlaybackAfterSeekToTimestamp < part.endTime {
                        self.renderSynchronizer.setRate(Float(self.renderSynchronizerRate), time: CMTimeMakeWithSeconds(part.startTime, preferredTimescale: 44000))
                        break
                    }
                }
            }
            
            self.loadedParts.removeAll(where: { partState in
                if !validParts.contains(where: { $0.id == partState.part.id }) {
                    return true
                }
                return false
            })
            
            for part in validParts {
                if !self.loadedParts.contains(where: { $0.part.id == part.id }) {
                    self.loadedParts.append(LoadedPart(part: part))
                    self.loadedParts.sort(by: { $0.part.startTime < $1.part.startTime })
                }
            }
            
            var playableDuration: Double = 0.0
            var previousValidPartEndTime: Double?
            
            for part in partsStateParts {
                if let previousValidPartEndTime {
                    if part.startTime > previousValidPartEndTime + 0.5 {
                        break
                    }
                } else if !validParts.contains(where: { $0.id == part.id }) {
                    continue
                }
                
                let partDuration: Double
                if part.startTime - 0.5 <= timestampSeconds && part.endTime + 0.5 > timestampSeconds {
                    partDuration = part.endTime - timestampSeconds
                } else if part.startTime - 0.5 > timestampSeconds {
                    partDuration = part.endTime - part.startTime
                } else {
                    partDuration = 0.0
                }
                playableDuration += partDuration
                previousValidPartEndTime = part.endTime
            }
            
            if self.pendingSeekTimestamp != nil {
                return
            }
            
            let loadedParts = self.loadedParts
            let dataQueue = self.dataQueue
            let isSoundEnabled = self.isSoundEnabled
            self.loadedPartsMediaData.with { [weak self] loadedPartsMediaData in
                guard !loadedPartsMediaData.hasFailed else { return }
                loadedPartsMediaData.ids = loadedParts.map(\.part.id)
                
                for part in loadedParts {
                    let ignoreAudioEditList = part.part.content.ignoreAudioEditList
                    if let loadedPart = loadedPartsMediaData.parts[part.part.id] {
                        if loadedPart.audio != nil, !isSoundEnabled {
                            loadedPartsMediaData.parts[part.part.id] = LoadedPart.MediaData(
                                video: loadedPart.video,
                                audio: nil
                            )
                        }
                    } else {
                        let video = LoadedPart.Media(
                            queue: dataQueue,
                            content: .tempFile(part.part.content),
                            mediaType: .video,
                            codecName: part.part.codecName,
                            offset: part.part.offsetTime
                        )
                        video.load(params: mediaDataReaderParams, updated: { [weak self] in self?.mediaDataAvailable() })
                        
                        var audio: LoadedPart.Media?
                        if isSoundEnabled {
                            let media = LoadedPart.Media(
                                queue: dataQueue,
                                content: .tempFile(part.part.content),
                                mediaType: .audio,
                                codecName: part.part.codecName,
                                offset: part.part.offsetTime,
                                ignoreEditList: ignoreAudioEditList
                            )
                            media.load(params: mediaDataReaderParams, updated: { [weak self] in self?.mediaDataAvailable() })
                            audio = media.reader != nil ? media : nil
                        }
                        
                        loadedPartsMediaData.parts[part.part.id] = LoadedPart.MediaData(
                            video: video,
                            audio: audio
                        )
                    }
                }
                
                var removedKeys: [ChunkMediaPlayerPart.Id] = []
                for (id, _) in loadedPartsMediaData.parts {
                    if !loadedPartsMediaData.ids.contains(id) {
                        removedKeys.append(id)
                    }
                }
                for id in removedKeys {
                    loadedPartsMediaData.parts.removeValue(forKey: id)
                }
                
                if !loadedPartsMediaData.notifiedHasSound, let part = loadedPartsMediaData.parts.values.first,
                   (part.audio?.reader as? IsolatedChunkMediaDataReader)?.isOpening != true {
                    loadedPartsMediaData.notifiedHasSound = true
                    let hasSound = part.audio?.reader?.hasAudio == true
                    Queue.mainQueue().async {
                        guard let self else {
                            return
                        }
                        if self.hasSound != hasSound {
                            self.hasSound = hasSound
                            self.resetMediaDataStarvation()
                            self.updateInternalState()
                        }
                    }
                }
            }

            if let previousValidPartEndTime, previousValidPartEndTime >= duration - 0.5 {
                isBuffering = false
            } else {
                isBuffering = playableDuration < self.minimumPlayableDuration
            }
        case let .directReader(directReader):
            var readerImpl: ChunkMediaPlayerPartsState.DirectReader.Impl?
            var playableDuration: Double = 0.0
            let directReaderSeekPosition = directReader.seekPosition
            if directReader.id == self.seekId {
                readerImpl = directReader.impl
                playableDuration = max(0.0, directReader.availableUntilPosition - timestampSeconds)
                if directReader.bufferedUntilEnd {
                    isBuffering = false
                } else {
                    isBuffering = playableDuration < 1.0
                }
            } else {
                playableDuration = 0.0
                isBuffering = true
            }
            
            let dataQueue = self.dataQueue
            self.loadedPartsMediaData.with { [weak self] loadedPartsMediaData in
                guard !loadedPartsMediaData.hasFailed else { return }
                if !loadedPartsMediaData.ids.isEmpty {
                    loadedPartsMediaData.ids = []
                }
                if !loadedPartsMediaData.parts.isEmpty {
                    loadedPartsMediaData.parts.removeAll()
                }
                
                if let readerImpl {
                    if let currentDirectMediaData = loadedPartsMediaData.directMediaData, let currentDirectReaderId = loadedPartsMediaData.directReaderId, currentDirectReaderId == directReaderSeekPosition {
                        if let video = currentDirectMediaData.video, let videoStream = readerImpl.video {
                            video.update(content: .directStream(videoStream))
                        }
                        if let audio = currentDirectMediaData.audio, let audioStream = readerImpl.audio {
                            audio.update(content: .directStream(audioStream))
                        }
                    } else {
                        let video = readerImpl.video.flatMap { media in
                            return LoadedPart.Media(
                                queue: dataQueue,
                                content: .directStream(media),
                                mediaType: .video,
                                codecName: media.codecName,
                                offset: 0.0
                            )
                        }
                        video?.load(params: mediaDataReaderParams, startAt: directReaderSeekPosition, updated: { [weak self] in self?.mediaDataAvailable() })
                        
                        let audio = readerImpl.audio.flatMap { media in
                            return LoadedPart.Media(
                                queue: dataQueue,
                                content: .directStream(media),
                                mediaType: .audio,
                                codecName: media.codecName,
                                offset: 0.0
                            )
                        }
                        audio?.load(params: mediaDataReaderParams, startAt: directReaderSeekPosition, updated: { [weak self] in self?.mediaDataAvailable() })
                        
                        loadedPartsMediaData.directMediaData = LoadedPart.MediaData(
                            video: video,
                            audio: audio
                        )
                    }
                    loadedPartsMediaData.directReaderId = directReaderSeekPosition
                    
                    if !loadedPartsMediaData.notifiedHasSound {
                        loadedPartsMediaData.notifiedHasSound = true
                        let hasSound = readerImpl.audio != nil
                        Queue.mainQueue().async {
                            guard let self else {
                                return
                            }
                            if self.hasSound != hasSound {
                                self.hasSound = hasSound
                                self.resetMediaDataStarvation()
                                self.updateInternalState()
                            }
                        }
                    }
                } else {
                    loadedPartsMediaData.directMediaData = nil
                    loadedPartsMediaData.directReaderId = nil
                }
            }
            
            if self.pendingSeekTimestamp != nil {
                return
            }
        }
        
        // A video no longer than the end tolerance is at its end from position 0, so it is not played:
        // its clock never moves. Its media is still requested while playback is asked for, so it shows
        // its first frame, and its end action runs once, below.
        let isTooShortToPlay = duration > 0.0 && duration <= ChunkMediaPlayerV2.endTolerance

        var effectiveRate: Double = 0.0
        if self.isPlaying {
            if !isBuffering && self.pendingVideoFrameTimestamp == nil && !isTooShortToPlay {
                effectiveRate = self.baseRate
            }
        }
        if !isBuffering {
            self.pendingContinuePlaybackAfterSeekToTimestamp = nil
        }
        
        //print("timestampSeconds: \(timestampSeconds) rate: \(effectiveRate)")
        
        let now = CACurrentMediaTime()
        if self.renderSynchronizerRate != effectiveRate {
            self.renderSynchronizerRate = effectiveRate
            self.renderSynchronizerRateReapplyNotBefore = 0.0
            self.renderSynchronizer.setRate(Float(effectiveRate), time: .invalid)
        } else if effectiveRate == 0.0, self.renderSynchronizer.rate != 0.0, now >= self.renderSynchronizerRateReapplyNotBefore {
            // The system can change the rate with no action by us, and the cached rate above cannot see
            // that, so reconcile against the real one — but only ever downwards. Re-imposing a non-zero
            // rate would fight the zeroing the system does on an audio interruption and run a silent
            // stream through the interruption, losing the listener's position.
            self.renderSynchronizerRateReapplyNotBefore = now + 1.0
            self.renderSynchronizer.setRate(0.0, time: .invalid)
        }

        if effectiveRate != 0.0 || (isTooShortToPlay && self.isPlaying) || (self.isPlaying && self.pendingVideoFrameTimestamp != nil) {
            self.triggerRequestMediaData(now: now, requestAudio: true)
        } else if self.pendingVideoFrameTimestamp != nil {
            self.triggerRequestMediaData(now: now, requestAudio: false)
        }
        
        if isBuffering {
            if self.bufferingStartTime == nil {
                self.bufferingStartTime = CFAbsoluteTimeGetCurrent()
            }
        } else {
            self.bufferingStartTime = nil
        }
        
        let playbackStatus: MediaPlayerPlaybackStatus
        if isBuffering || self.pendingVideoFrameTimestamp != nil {
            playbackStatus = .buffering(initial: false, whilePlaying: self.isPlaying)
        } else if self.isPlaying {
            playbackStatus = .playing
        } else {
            playbackStatus = .paused
        }
        let isPlayingLike = self.isPlaying
        let status = MediaPlayerStatus(
            generationTimestamp: isPlayingLike ? CACurrentMediaTime() : 0.0,
            duration: duration,
            dimensions: self.videoDimensions,
            timestamp: timestampSeconds,
            baseRate: self.baseRate,
            volume: self.volume,
            seekId: self.seekId,
            status: playbackStatus
        )
        self.emitStatus(status, isPlayingLike: isPlayingLike, now: now)
        
        if self.shouldNotifySeeked {
            self.shouldNotifySeeked = false
            self.onSeeked?()
        }

        if self.isPlaying, duration > 0.0 && timestampSeconds >= duration - ChunkMediaPlayerV2.endTolerance {
            if !self.stoppedAtEnd {
                switch self.actionAtEnd {
                case let .loop(f):
                    // Looping a video that is too short to play would seek to where its clock already is,
                    // and that no-op seek re-enters this check synchronously, without bound.
                    if isTooShortToPlay {
                        self.stoppedAtEnd = true
                        self.pause()
                    } else {
                        self.stoppedAtEnd = false
                        self.seek(timestamp: 0.0, play: true, notify: true)
                    }
                    f?()
                case .stop:
                    self.stoppedAtEnd = true
                    self.pause()
                case let .action(f):
                    self.stoppedAtEnd = true
                    self.pause()
                    f()
                case let .loopDisablingSound(f):
                    if isTooShortToPlay {
                        self.stoppedAtEnd = true
                        self.pause()
                    } else {
                        self.stoppedAtEnd = false
                        self.isSoundEnabled = false
                        self.seek(timestamp: 0.0, play: true, notify: true)
                    }
                    f()
                }
            }
        }
    }
    
    public func play() {
        guard !hasFailed else { return }
        if let player = isolatedDirectPlayer { player.play(); return }
        if self.stoppedAtEnd {
            self.seek(timestamp: 0.0, play: true)
            return
        }
        self.isPlaying = true
        self.resetMediaDataStarvation()
        self.updateInternalState()
    }

    public func playOnceWithSound(playAndRecord: Bool, seek: MediaPlayerSeek) {
        guard !hasFailed else { return }
        if let player = isolatedDirectPlayer {
            player.setSoundEnabled(true, playAndRecord: playAndRecord)
            player.play()
            switch seek {
            case .none, .automatic: break
            case .start: player.seek(timestamp: 0, play: true)
            case let .timecode(timestamp): player.seek(timestamp: timestamp, play: true)
            }
            return
        }
        self.isPlaying = true
        let enablesSound = !self.isSoundEnabled
        self.isSoundEnabled = true
        self.resetMediaDataStarvation()

        switch seek {
        case .automatic, .none:
            if enablesSound {
                let currentTimestamp: CMTime
                if let pendingSeekTimestamp = self.pendingSeekTimestamp {
                    currentTimestamp = CMTimeMakeWithSeconds(pendingSeekTimestamp, preferredTimescale: 44000)
                } else {
                    currentTimestamp = self.synchronizerCurrentTime()
                }
                self.seek(timestamp: currentTimestamp.seconds.isFinite ? currentTimestamp.seconds : 0.0, play: nil)
            } else {
                self.updateInternalState()
            }
        case .start:
            self.seek(timestamp: 0.0, play: nil)
        case let .timecode(timestamp):
            self.seek(timestamp: timestamp, play: nil)
        }
    }

    public func setSoundMuted(soundMuted: Bool) {
        if let player = isolatedDirectPlayer { self.isMuted = soundMuted; player.setVolume(soundMuted ? 0 : volume); return }
        if self.isMuted != soundMuted {
            self.isMuted = soundMuted
            if let audioRenderer = self.audioRenderer {
                audioRenderer.isMuted = self.isMuted
            }
        }
    }

    public func continuePlayingWithoutSound(seek: MediaPlayerSeek) {
        guard !hasFailed else { return }
        if let player = isolatedDirectPlayer {
            player.setSoundEnabled(false, playAndRecord: false)
            player.play()
            switch seek {
            case .none, .automatic: break
            case .start: player.seek(timestamp: 0, play: true)
            case let .timecode(timestamp): player.seek(timestamp: timestamp, play: true)
            }
            return
        }
        self.isSoundEnabled = false
        self.isPlaying = true
        self.resetMediaDataStarvation()
        self.updateInternalState()
        
        switch seek {
        case .automatic, .none:
            break
        case .start:
            self.seek(timestamp: 0.0, play: nil)
        case let .timecode(timestamp):
            self.seek(timestamp: timestamp, play: nil)
        }
    }

    public func setForceAudioToSpeaker(_ value: Bool) {
        isolatedDirectPlayer?.setForceAudioToSpeaker(value)
    }

    public func setKeepAudioSessionWhilePaused(_ value: Bool) {
        isolatedDirectPlayer?.setKeepAudioSessionWhilePaused(value)
    }

    public func pause() {
        if let player = isolatedDirectPlayer { player.pause(); return }
        self.isPlaying = false
        self.updateInternalState()
    }

    public func togglePlayPause(faded: Bool) {
        guard !hasFailed else { return }
        if let player = isolatedDirectPlayer { player.togglePlayPause(); return }
        if !self.isPlaying && self.stoppedAtEnd {
            self.seek(timestamp: 0.0, play: true)
            return
        }
        if self.isPlaying {
            self.isPlaying = false
        } else {
            self.isPlaying = true
        }
        self.resetMediaDataStarvation()
        self.updateInternalState()
    }
    
    public func seek(timestamp: Double, play: Bool?) {
        self.seek(timestamp: timestamp, play: play, notify: true)
    }
        
    private func seek(timestamp: Double, play: Bool?, notify: Bool) {
        guard !hasFailed else { return }
        if let player = isolatedDirectPlayer {
            player.seek(timestamp: timestamp, play: play)
            if notify { self.onSeeked?() }
            return
        }
        let currentTimestamp: CMTime
        if let pendingSeekTimestamp = self.pendingSeekTimestamp {
            currentTimestamp = CMTimeMakeWithSeconds(pendingSeekTimestamp, preferredTimescale: 44000)
        } else {
            currentTimestamp = self.synchronizerCurrentTime()
        }
        let currentTimestampSeconds = currentTimestamp.seconds
        if currentTimestampSeconds == timestamp {
            if let play {
                self.isPlaying = play
            }
            if notify {
                self.shouldNotifySeeked = true
            }
            if !self.didSetSourceSeek {
                self.didSetSourceSeek = true
                self.pendingVideoFrameTimestamp = timestamp
                self.source.seek(id: self.seekId, position: timestamp)
            }
            self.resetMediaDataStarvation()
            self.updateInternalState()
            return
        }
        
        self.seekId += 1
        let _ = self.renderGeneration.swap(self.seekId)
        self.seekTimestamp = timestamp
        let seekId = self.seekId
        self.pendingSeekTimestamp = timestamp
        self.pendingVideoFrameTimestamp = timestamp
        self.pendingVideoFramePresentation = nil
        self.pendingContinuePlaybackAfterSeekToTimestamp = timestamp
        if let play {
            self.isPlaying = play
        }
        if notify {
            self.shouldNotifySeeked = true
        }
        
        //print("Seek to \(timestamp)")
        self.renderSynchronizerRate = 0.0
        self.renderSynchronizer.setRate(0.0, time: .invalid)

        self.videoIsRequestingMediaData = false
        if #available(macOS 14.0, *) {
            self.videoRenderer.sampleBufferRenderer.stopRequestingMediaData()
            self.videoRenderer.sampleBufferRenderer.flush()
        } else {
            self.videoRenderer.stopRequestingMediaData()
            self.videoRenderer.flush()
        }
        if let audioRenderer = self.audioRenderer {
            self.audioIsRequestingMediaData = false
            audioRenderer.stopRequestingMediaData()
            audioRenderer.flush()
        }
        self.renderSynchronizer.setRate(0.0, time: CMTimeMakeWithSeconds(timestamp, preferredTimescale: 44000))
        self.resetMediaDataStarvation()
        self.updateInternalState()

        self.didSetSourceSeek = true
        self.source.seek(id: self.seekId, position: timestamp)
        
        self.loadedPartsMediaData.with { [weak self] loadedPartsMediaData in
            loadedPartsMediaData.parts.removeAll()
            loadedPartsMediaData.seekFromMinTimestamp = timestamp
            loadedPartsMediaData.directMediaData = nil
            loadedPartsMediaData.directReaderId = nil
            loadedPartsMediaData.audioBufferTimingState = nil
            loadedPartsMediaData.lastVideoSeekFrame = nil
            
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                
                if self.seekId == seekId {
                    self.pendingSeekTimestamp = nil
                    self.stoppedAtEnd = false
                    self.updateInternalState()
                }
            }
        }
    }

    public func setBaseRate(_ baseRate: Double) {
        if let player = isolatedDirectPlayer { player.setBaseRate(baseRate); return }
        self.baseRate = baseRate
        self.resetMediaDataStarvation()
        self.updateInternalState()
    }

    private func noteVideoStarvation(didEnqueue: Bool) {
        self.videoStarvationBackoff = didEnqueue ? 0.0 : (self.videoStarvationBackoff <= 0.0 ? 1.0 / 60.0 : min(self.videoStarvationBackoff * 2.0, 1.0))
        self.videoRearmNotBefore = CACurrentMediaTime() + self.videoStarvationBackoff
    }

    private func noteAudioStarvation(didEnqueue: Bool) {
        self.audioStarvationBackoff = didEnqueue ? 0.0 : (self.audioStarvationBackoff <= 0.0 ? 1.0 / 60.0 : min(self.audioStarvationBackoff * 2.0, 1.0))
        self.audioRearmNotBefore = CACurrentMediaTime() + self.audioStarvationBackoff
    }

    private func mediaDataAvailable() {
        Queue.mainQueue().async { [weak self] in
            guard let self else { return }
            self.resetMediaDataStarvation()
            self.updateInternalState()
        }
    }

    private func resetMediaDataStarvation() {
        self.videoStarvationBackoff = 0.0
        self.audioStarvationBackoff = 0.0
        self.videoRearmNotBefore = 0.0
        self.audioRearmNotBefore = 0.0
    }

    private static func differsBeyondTiming(_ lhs: MediaPlayerStatus, _ rhs: MediaPlayerStatus) -> Bool {
        // Exhaustive over MediaPlayerStatus except generationTimestamp and timestamp. A field added to
        // MediaPlayerStatus and not added here is silently throttled to the heartbeat rate.
        return lhs.duration != rhs.duration || lhs.dimensions != rhs.dimensions || lhs.baseRate != rhs.baseRate || lhs.seekId != rhs.seekId || lhs.status != rhs.status || lhs.volume != rhs.volume
    }

    private func emitStatus(_ status: MediaPlayerStatus, isPlayingLike: Bool, now: Double) {
        let shouldEmit: Bool
        if let lastEmittedStatus = self.lastEmittedStatus {
            if ChunkMediaPlayerV2.differsBeyondTiming(status, lastEmittedStatus) {
                shouldEmit = true
            } else if isPlayingLike {
                shouldEmit = now - self.lastStatusEmitTimestamp >= 1.0 / 10.0
            } else {
                shouldEmit = status.timestamp != lastEmittedStatus.timestamp
            }
        } else {
            shouldEmit = true
        }
        if !shouldEmit {
            return
        }

        self.lastEmittedStatus = status
        self.lastStatusEmitTimestamp = now
        self.statusPromise.set(status)
    }

    private func failPlayback(seekId: Int) {
        guard self.seekId == seekId, !hasFailed else { return }
        hasFailed = true
        self.seekId += 1
        let _ = renderGeneration.swap(self.seekId)
        isPlaying = false
        pendingSeekTimestamp = nil
        pendingVideoFrameTimestamp = nil
        pendingVideoFramePresentation = nil
        pendingContinuePlaybackAfterSeekToTimestamp = nil
        shouldNotifySeeked = false
        renderSynchronizerRate = 0
        renderSynchronizer.setRate(0, time: .invalid)
        videoIsRequestingMediaData = false
        audioIsRequestingMediaData = false
        if #available(macOS 14.0, *) {
            videoRenderer.sampleBufferRenderer.stopRequestingMediaData()
        } else {
            videoRenderer.stopRequestingMediaData()
        }
        videoRenderer.flushAndRemoveImage()
        audioRenderer?.stopRequestingMediaData()
        audioRenderer?.flush()
        partsStateDisposable?.dispose()
        partsStateDisposable = nil
        updateTimer?.invalidate()
        updateTimer = nil
        loadedParts.removeAll()
        loadedPartsMediaData.with { data in
            data.hasFailed = true
            data.parts.removeAll()
            data.ids.removeAll()
            data.directMediaData = nil
            data.lastVideoSeekFrame = nil
            data.audioBufferTimingState = nil
        }
        let timestamp = synchronizerCurrentTime().seconds
        source.updatePlaybackState(seekTimestamp: seekTimestamp, position: timestamp, isPlaying: false)
        statusPromise.set(MediaPlayerStatus(generationTimestamp: 0, duration: partsState.duration ?? 0, dimensions: videoDimensions, timestamp: timestamp, baseRate: baseRate, volume: volume, seekId: self.seekId, status: .paused))
    }

    private func triggerRequestMediaData(now: Double, requestAudio: Bool) {
        let loadedPartsMediaData = self.loadedPartsMediaData
        let seekId = self.seekId
        let renderGeneration = self.renderGeneration
        let videoSeekTimestamp = self.pendingVideoFrameTimestamp

        if !self.videoIsRequestingMediaData, now >= self.videoRearmNotBefore {
            self.videoIsRequestingMediaData = true
            
            let videoTarget: AVQueuedSampleBufferRendering
            if #available(macOS 14.0, *) {
                videoTarget = self.videoRenderer.sampleBufferRenderer
            } else {
                videoTarget = self.videoRenderer
            }
        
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
                        Queue.mainQueue().async { [weak self] in self?.failPlayback(seekId: seekId) }
                        return
                    }
                    let needsRearm = bufferFillResult.bufferIsReadyForMoreData
                    let seekFrame = bufferFillResult.seekFrame
                    if needsRearm {
                        // The renderer still wants data we do not have. Record the starvation instead of
                        // re-arming from here: re-arming would immediately invoke this block again.
                        videoTarget.stopRequestingMediaData()
                    }
                    if needsRearm || seekFrame != nil || bufferFillResult.dimensions != nil {
                        let didEnqueue = bufferFillResult.didEnqueue
                        let dimensions = bufferFillResult.dimensions
                        Queue.mainQueue().async {
                            guard let self, self.seekId == seekId else {
                                return
                            }
                            if let dimensions {
                                self.onVideoFrameDimensions?(dimensions)
                            }
                            if let seekFrame {
                                if reportsDimensions, dimensions == nil {
                                    self.onVideoFrameDimensions?(Self.presentationDimensions(seekFrame))
                                }
                                self.presentVideoSeekFrame(seekFrame, seekId: seekId)
                            } else if needsRearm {
                                self.videoIsRequestingMediaData = false
                                self.noteVideoStarvation(didEnqueue: didEnqueue)
                            }
                            self.updateTimerState()
                        }
                    }
                    if !didNotifySentVideoFrames && bufferFillResult.didEnqueue {
                        Queue.mainQueue().async {
                            guard let self, self.seekId == seekId else {
                                return
                            }
                            if self.didNotifySentVideoFrames {
                                return
                            }
                            self.didNotifySentVideoFrames = true
                            if #available(macOS 14.4, *) {
                            } else {
                                self.playerNode?.hasSentFramesToDisplay?()
                            }
                        }
                    }
                }
            })
        }
        
        if requestAudio, !self.audioIsRequestingMediaData, now >= self.audioRearmNotBefore, let audioRenderer = self.audioRenderer {
            self.audioIsRequestingMediaData = true
            let loadedPartsMediaData = self.loadedPartsMediaData
            let audioTarget = audioRenderer
            audioTarget.stopRequestingMediaData()
            audioTarget.requestMediaDataWhenReady(on: self.dataQueue.queue, using: { [weak self] in
                if let loadedPartsMediaData = loadedPartsMediaData.unsafeGet() {
                    let bufferFillResult = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: audioTarget, loadedPartsMediaData: loadedPartsMediaData, isVideo: false, videoSeekTimestamp: nil, generation: renderGeneration, expectedGeneration: seekId)
                    guard renderGeneration.with({ $0 == seekId }) else {
                        return
                    }
                    if bufferFillResult.failed {
                        audioTarget.stopRequestingMediaData()
                        Queue.mainQueue().async { [weak self] in self?.failPlayback(seekId: seekId) }
                        return
                    }
                    if bufferFillResult.bufferIsReadyForMoreData {
                        audioTarget.stopRequestingMediaData()
                        let didEnqueue = bufferFillResult.didEnqueue
                        Queue.mainQueue().async {
                            guard let self, self.seekId == seekId else {
                                return
                            }
                            self.audioIsRequestingMediaData = false
                            self.noteAudioStarvation(didEnqueue: didEnqueue)
                        }
                    }
                }
            })
        }
    }

    private func presentVideoSeekFrame(_ sampleBuffer: CMSampleBuffer, seekId: Int) {
        let didEnqueue = self.renderGeneration.with { generation in
            guard generation == seekId else {
                return false
            }
            if #available(macOS 14.0, *) {
                self.videoRenderer.sampleBufferRenderer.enqueue(sampleBuffer)
            } else {
                self.videoRenderer.enqueue(sampleBuffer)
            }
            return true
        }
        guard didEnqueue else {
            return
        }
        let surface = CMSampleBufferGetImageBuffer(sampleBuffer).flatMap { CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }
        self.pendingVideoFramePresentation = (surface.map { IOSurfaceGetID($0) }, CACurrentMediaTime())
        if !self.didNotifySentVideoFrames {
            self.didNotifySentVideoFrames = true
            if #available(macOS 14.4, *) {
            } else {
                self.playerNode?.hasSentFramesToDisplay?()
            }
        }
        self.updateInternalState()
    }

    private static func sampleBufferForImmediateDisplay(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: sampleBuffer, sampleBufferOut: &copy) == noErr, let copy else {
            return nil
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true) as? [NSMutableDictionary], let attachment = attachments.first {
            attachment.removeObject(forKey: kCMSampleAttachmentKey_DoNotDisplay)
            attachment[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return copy
    }

    private static func presentationDimensions(_ sample: CMSampleBuffer) -> CGSize {
        guard let description = CMSampleBufferGetFormatDescription(sample) else {
            return .zero
        }
        return CMVideoFormatDescriptionGetPresentationDimensions(description, usePixelAspectRatio: true, useCleanAperture: true)
    }

    private static func fillRendererBuffer(bufferTarget: AVQueuedSampleBufferRendering, loadedPartsMediaData: LoadedPartsMediaData, isVideo: Bool, videoSeekTimestamp: Double?, generation: Atomic<Int>, expectedGeneration: Int, reportsDimensions: Bool = false) -> (bufferIsReadyForMoreData: Bool, didEnqueue: Bool, seekFrame: CMSampleBuffer?, failed: Bool, dimensions: CGSize?) {
        var result = (bufferIsReadyForMoreData: true, didEnqueue: false, seekFrame: Optional<CMSampleBuffer>.none, failed: loadedPartsMediaData.hasFailed, dimensions: Optional<CGSize>.none)
        guard !result.failed else { return result }
        func enqueue(_ sampleBuffer: CMSampleBuffer) -> Bool {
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
            var selectedMedia: (media: LoadedPart.Media, direct: Bool)?
            var hasFinishedMedia = false
            for id in loadedPartsMediaData.ids {
                guard let part = loadedPartsMediaData.parts[id], let media = isVideo ? part.video : part.audio else {
                    continue
                }
                hasFinishedMedia = hasFinishedMedia || media.isFinished
                if !media.isFinished, media.reader != nil {
                    selectedMedia = (media, false)
                    break
                }
            }
            if selectedMedia == nil, let direct = loadedPartsMediaData.directMediaData, let media = isVideo ? direct.video : direct.audio {
                hasFinishedMedia = hasFinishedMedia || media.isFinished
                if !media.isFinished, media.reader != nil {
                    selectedMedia = (media, true)
                }
            }
            guard let selectedMedia, let reader = selectedMedia.media.reader else {
                if isVideo, videoSeekTimestamp != nil, hasFinishedMedia {
                    if let last = loadedPartsMediaData.lastVideoSeekFrame {
                        result.seekFrame = sampleBufferForImmediateDisplay(last)
                    }
                    loadedPartsMediaData.lastVideoSeekFrame = nil
                }
                break
            }
            let media = selectedMedia.media
            media.didBeginReading = true
            switch reader.readSampleBuffer() {
            case let .frame(originalSample):
                var sample = originalSample
                if media.offset != 0.0, let shifted = createSampleBuffer(fromSampleBuffer: sample, withTimeOffset: CMTimeMakeWithSeconds(media.offset, preferredTimescale: CMSampleBufferGetPresentationTimeStamp(sample).timescale), duration: nil) {
                    sample = shifted
                }
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                let minimumTimestamp = loadedPartsMediaData.seekFromMinTimestamp ?? videoSeekTimestamp
                let isPreroll = minimumTimestamp.map { timestamp < $0 } ?? false
                if isPreroll {
                    if isVideo {
                        if videoSeekTimestamp != nil, CMSampleBufferGetImageBuffer(sample) != nil {
                            loadedPartsMediaData.lastVideoSeekFrame = sample
                            continue
                        }
                        var copy: CMSampleBuffer?
                        CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: sample, sampleBufferOut: &copy)
                        if let copy, let attachments = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true) as? [NSMutableDictionary], let attachment = attachments.first {
                            attachment[kCMSampleAttachmentKey_DoNotDisplay] = true
                            sample = copy
                        }
                    } else {
                        continue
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
                    sample = normalizeAudioSampleBuffer(sample, state: &loadedPartsMediaData.audioBufferTimingState)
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
                loadedPartsMediaData.hasFailed = true
                loadedPartsMediaData.parts.removeAll()
                loadedPartsMediaData.ids.removeAll()
                loadedPartsMediaData.directMediaData = nil
                loadedPartsMediaData.lastVideoSeekFrame = nil
                loadedPartsMediaData.audioBufferTimingState = nil
                result.failed = true
                return result
            }
        }
        return result
    }

    private static func normalizeAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer, state: inout AudioBufferTimingState?) -> CMSampleBuffer {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let sampleCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard pts.seconds.isFinite, sampleCount > 0, let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            state = nil
            return sampleBuffer
        }

        let sampleRateValue = streamDescription.pointee.mSampleRate
        let roundedSampleRate = sampleRateValue.rounded()
        guard sampleRateValue.isFinite, roundedSampleRate > 0.0, roundedSampleRate <= Double(Int32.max), abs(sampleRateValue - roundedSampleRate) < 0.001 else {
            state = nil
            return sampleBuffer
        }
        let sampleRate = CMTimeScale(roundedSampleRate)
        let sampleCountValue = Int64(sampleCount)

        guard var currentState = state, currentState.sampleRate == sampleRate else {
            state = AudioBufferTimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
            return sampleBuffer
        }

        let expectedPts = CMTimeAdd(currentState.anchorPts, CMTime(value: currentState.nextSampleOffset, timescale: currentState.sampleRate))
        let inputDelta = CMTimeSubtract(pts, expectedPts).seconds
        guard inputDelta.isFinite, abs(inputDelta) <= 2.0 / 1000.0 else {
            state = AudioBufferTimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
            return sampleBuffer
        }

        let normalizedSampleBuffer: CMSampleBuffer
        if CMTimeCompare(pts, expectedPts) == 0 {
            normalizedSampleBuffer = sampleBuffer
        } else {
            let timeOffset = CMTimeSubtract(expectedPts, pts)
            guard let updatedSampleBuffer = createSampleBuffer(fromSampleBuffer: sampleBuffer, withTimeOffset: timeOffset, duration: nil) else {
                state = AudioBufferTimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
                return sampleBuffer
            }
            normalizedSampleBuffer = updatedSampleBuffer
        }

        let (nextSampleOffset, overflow) = currentState.nextSampleOffset.addingReportingOverflow(sampleCountValue)
        if overflow {
            state = AudioBufferTimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
        } else {
            currentState.nextSampleOffset = nextSampleOffset
            state = currentState
        }
        return normalizedSampleBuffer
    }
}

private func createSampleBuffer(fromSampleBuffer sampleBuffer: CMSampleBuffer, withTimeOffset timeOffset: CMTime, duration: CMTime?) -> CMSampleBuffer? {
    var itemCount: CMItemCount = 0
    var status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &itemCount)
    if status != 0 {
        return nil
    }
    
    var timingInfo = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(duration: CMTimeMake(value: 0, timescale: 0), presentationTimeStamp: CMTimeMake(value: 0, timescale: 0), decodeTimeStamp: CMTimeMake(value: 0, timescale: 0)), count: itemCount)
    status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: itemCount, arrayToFill: &timingInfo, entriesNeededOut: &itemCount)
    if status != 0 {
        return nil
    }
    
    if let dur = duration {
        for i in 0 ..< itemCount {
            timingInfo[i].decodeTimeStamp = CMTimeAdd(timingInfo[i].decodeTimeStamp, timeOffset)
            timingInfo[i].presentationTimeStamp = CMTimeAdd(timingInfo[i].presentationTimeStamp, timeOffset)
            timingInfo[i].duration = dur
        }
    } else {
        for i in 0 ..< itemCount {
            timingInfo[i].decodeTimeStamp = CMTimeAdd(timingInfo[i].decodeTimeStamp, timeOffset)
            timingInfo[i].presentationTimeStamp = CMTimeAdd(timingInfo[i].presentationTimeStamp, timeOffset)
        }
    }
    
    var sampleBufferOffset: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: itemCount, sampleTimingArray: &timingInfo, sampleBufferOut: &sampleBufferOffset)
    
    if let output = sampleBufferOffset {
        return output
    } else {
        return nil
    }
}
