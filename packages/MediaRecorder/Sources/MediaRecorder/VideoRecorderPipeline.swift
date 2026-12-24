import Foundation
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import OnDeviceSpeech
import FeatureNavigation
import ObjcUtils

public typealias VideoCameraRecordingStatus = VideoRecordingStatus<PlatformImage>

public protocol VideoCameraGLRenderer: AnyObject {
    var outputFormatDescription: AnyObject? { get }
    var decorationFrame: Int { get set }
    func setDecorationWatermark(_ watermark: PlatformImage, planeFrames: PlatformImage, planeFrameCount: Int)
    func prepareForInput(with inputFormatDescription: AnyObject, outputRetainedBufferCountHint: Int) -> Bool
    func renderPixelBuffer(_ pixelBuffer: AnyObject) -> AnyObject?
}

private let videoCameraRetainedBufferCount: Int = 16

private let roundVideoPlaneFrameCount = 27

private let roundVideoDecorationQueue = Queue(name: "org.telegram.InstantVideoDecoration", qos: .userInitiated)

private let roundVideoDecorationBudget: TimeInterval = 1.5

private func roundVideoDecoration(deadline: Double) -> (watermark: PlatformImage, planeFrames: PlatformImage)? {
    guard let corner = TelegramVectorIcons.named("RoundVideoCorner") else {
        return nil
    }
    let watermark = TelegramThemeHooks.platformImage(corner)
    guard let data = LoomAssets.data("PlaneLogoPlain"), let animation = LottieRenderHooks.shared.makeRendererFromData(data, nil, 5 * 1024 * 1024) else {
        return nil
    }
    let frameSize = 68
    let bytesPerRow = frameSize * 4
    let frameByteCount = bytesPerRow * frameSize
    var bytes = Data(capacity: frameByteCount * roundVideoPlaneFrameCount)
    for index in 0 ..< roundVideoPlaneFrameCount {
        let remaining = deadline - Date().timeIntervalSinceReferenceDate
        var frame = [UInt8](repeating: 0, count: frameByteCount)
        guard remaining > 0, animation.renderFrameWaiting(with: Int32(index * 2), pixels: &frame, width: Int32(frameSize), height: Int32(frameSize), bytesPerRow: Int32(bytesPerRow), timeout: remaining) else {
            return nil
        }
        for offset in stride(from: 0, to: frameByteCount, by: 4) {
            frame.swapAt(offset, offset + 2)
        }
        bytes.append(contentsOf: frame)
    }
    guard let planeFrames = PlatformImage(width: frameSize, height: frameSize * roundVideoPlaneFrameCount, pixels: PlatformPixels(premultipliedRGBA: bytes)) else {
        return nil
    }
    return (watermark, planeFrames)
}

public class VideoRecorderPipeline {
    private let movies: PlatformVideoMessageMovies?
    private var capture: PlatformVideoMessageCapture?

    private var outputVideoFormatDescription: AnyObject?
    private var outputAudioFormatDescription: AnyObject?

    public private(set) var thumbnail: PlatformImage?

    public var session: AnyObject? { capture?.nativeSession }

    public let config: VideoMessageConfig
    public private(set) var encodedSide = 0

    private var status: VideoCameraRecordingStatus = .idle {
        didSet {
            statePromise.set(status)
        }
    }

    public let statePromise: ValuePromise<VideoCameraRecordingStatus> = ValuePromise(.idle, ignoreRepeated: true)
    public let powerAndDuration: Promise<(Float, Double)> = Promise()

    public var pausedInfo: Signal<ChatRecordingPreviewData?, NoError> {
        return statePromise.get() |> map { state in
            if case let .paused(info) = state {
                return info
            }
            return nil
        } |> distinctUntilChanged
    }

    private let renderer: (any VideoCameraGLRenderer)?
    private let decoration: Atomic<(watermark: PlatformImage, planeFrames: PlatformImage)?> = Atomic(value: nil)
    private var renderingEnabled: Bool = false

    private var recorder: PlatformVideoMessageWriter?

    private let path: String
    private let url: URL
    private var currentURL: URL
    private var segments: [URL] = []
    private var derivedFiles: [String] = []
    private var composedFile: String?
    private var compositionRequestId = UUID()
    private var sentPath: String?
    private var isDiscarded: Bool = false
    private var completedDuration: Double = 0
    private var isPaused: Bool = false
    private var recorderPreparing: Bool = false
    private var finishAfterPrepare: Bool = false
    private var finishPending: Bool = false
    private let composeDisposable = MetaDisposable()

    private var currentSegmentDuration: Double {
        let duration = recorder?.duration ?? 0
        return duration.isNaN ? 0 : duration
    }

    private var decorationStartTime: Double?

    static let queue: Queue = Queue(name: "org.telegram.InstantVideoQueue")

    private let startRecordAfterAudioBuffer: Atomic<Bool> = Atomic(value: false)
    private var pipelineSetupFailed: Bool = false

    public static let videoMessageMaxDuration: Double = 60

    private var liveUploading: PreUploadManager?

    public init(path: String, config: VideoMessageConfig, liveUploading: PreUploadManager?, movies: PlatformVideoMessageMovies? = Platform.current.videoMessageMovies, capture: PlatformVideoMessageCapture? = nil) {
        self.path = path
        let url = URL(fileURLWithPath: path)
        self.url = url
        self.currentURL = url
        self.liveUploading = liveUploading
        self.config = config
        self.movies = movies
        self.renderer = MediaRecorderHooks.shared.makeVideoCameraGLRenderer?()

        self.recorder = makeWriter(url: url)
        self.capture = capture ?? movies?.capture(queue: VideoRecorderPipeline.queue.queue) { [weak self] sample in
            self?.receive(sample)
        }

        let decoration = self.decoration
        let deadline = Date().timeIntervalSinceReferenceDate + roundVideoDecorationBudget
        roundVideoDecorationQueue.async {
            if Date().timeIntervalSinceReferenceDate < deadline, let value = roundVideoDecoration(deadline: deadline) {
                _ = decoration.swap(value)
            }
        }
    }

    private func makeWriter(url: URL) -> PlatformVideoMessageWriter? {
        weak var weakWriter: PlatformVideoMessageWriter?
        let writer = movies?.writer(url: url, callbackQueue: VideoRecorderPipeline.queue.queue) { [weak self] event in
            guard let self, let writer = weakWriter else { return }
            self.handleWriterEvent(event, from: writer)
        }
        weakWriter = writer
        return writer
    }

    private func handleWriterEvent(_ event: PlatformVideoMessageEvent, from writer: PlatformVideoMessageWriter) {
        switch event {
        case .prepared:
            guard writer === self.recorder else { return }
            self.recorderPreparing = false
            if self.finishAfterPrepare {
                self.finishAfterPrepare = false
                self.recorder?.finish()
            }
        case .failed:
            guard writer === self.recorder, !self.isDiscarded else { return }
            self.recorderPreparing = false
            self.finishAfterPrepare = false
            self.finishPending = false
            self.status = .failed
        case .finished:
            guard writer === self.recorder, self.finishPending, !self.isDiscarded else { return }
            self.finishPending = false
            if let duration = recordingVideoDuration(MediaRecorderHooks.shared.makeVideoAsset?(self.currentURL)) {
                self.segments.append(self.currentURL)
                self.completedDuration += duration
            }

            switch self.status {
            case .startingRecording, .recording, .madeThumbnail:
                self.composedRecording { [weak self] result in
                    guard let self, !self.isDiscarded, self.isPaused else { return }
                    guard let (path, duration) = result else {
                        self.status = .failed
                        return
                    }
                    self.status = .paused(info: ChatRecordingPreviewData(path: path, duration: duration, waveform: nil, thumb: self.thumbnail))
                }
            case .stoppingRecording:
                if self.completedDuration >= 0.5 {
                    self.finishWithComposedResult()
                } else {
                    self.dispose()
                }
            default:
                self.finishWithComposedResult()
            }
        }
    }

    private func setupVideoPipelineWithInputFormatDescription(_ inputFormatDescription: AnyObject) {
        if let decoration = self.decoration.with({ $0 }) {
            renderer?.setDecorationWatermark(decoration.watermark, planeFrames: decoration.planeFrames, planeFrameCount: roundVideoPlaneFrameCount)
        }
        let prepared = renderer?.prepareForInput(with: inputFormatDescription, outputRetainedBufferCountHint: videoCameraRetainedBufferCount) ?? false
        self.outputVideoFormatDescription = renderer?.outputFormatDescription

        if !prepared || self.outputVideoFormatDescription == nil {
            self.pipelineSetupFailed = true
            self.status = .failed
            return
        }

        self.startRecording()
    }

    private let skip: Atomic<Int32> = Atomic(value: 0)

    private func receive(_ sample: PlatformVideoMessageCaptureSample) {
        if self.skip.modify({ $0 + 1 }) < 10 {
            return
        }

        switch sample {
        case let .video(formatDescription, pixelBuffer, presentationTime, presentationSeconds):
            if self.outputVideoFormatDescription != nil {
                self.renderVideoFrame(pixelBuffer: pixelBuffer, presentationTime: presentationTime, presentationSeconds: presentationSeconds)
            } else if !pipelineSetupFailed {
                self.setupVideoPipelineWithInputFormatDescription(formatDescription)
            }
        case let .audio(formatDescription, sampleBuffer, audioLevels):
            self.outputAudioFormatDescription = formatDescription

            if startRecordAfterAudioBuffer.swap(false) {
                self.startRecording()
                return
            }

            if isPaused {
                return
            }

            recorder?.append(audio: sampleBuffer)

            if renderingEnabled {
                let duration = completedDuration + currentSegmentDuration
                let power = audioLevels.map { Float(mappingRange(Double($0), -60, 0, 0, 1)) }.max() ?? 0
                powerAndDuration.set(.single((power, duration)))
            }
        }
        liveUploading?.fileDidChangedSize(false)
    }

    private func renderVideoFrame(pixelBuffer: AnyObject, presentationTime: Any, presentationSeconds: Double) {
        var renderedPixelBuffer: AnyObject?

        if renderingEnabled, !isPaused {
            let decorationStartTime = self.decorationStartTime ?? presentationSeconds
            self.decorationStartTime = decorationStartTime
            let decorationTime = presentationSeconds - decorationStartTime
            renderer?.decorationFrame = decorationTime.isFinite ? Int(max(0, decorationTime) * 30) : 0

            renderedPixelBuffer = renderer?.renderPixelBuffer(pixelBuffer)
        }
        if let renderedPixelBuffer {
            if thumbnail == nil, let thumb = movies?.thumbnail(from: renderedPixelBuffer) {
                status = .madeThumbnail(thumb)
                thumbnail = thumb
            }
            recorder?.append(pixelBuffer: renderedPixelBuffer, presentationTime: presentationTime)
        }
    }

    private func startRecording() {
        if renderingEnabled {
            return
        }

        if outputAudioFormatDescription == nil {
            _ = startRecordAfterAudioBuffer.swap(true)
            return
        }

        renderingEnabled = true
        status = .recording

        configureRecorderTracks()
    }

    private func configureRecorderTracks() {
        let audioSettings = movies?.audioSettings(bitrate: Int32(config.audioBitrate))
        let videoSettings = movies?.videoSettings(bitrate: Int32(config.videoBitrate))
        encodedSide = movies?.videoSide(for: videoSettings) ?? 0

        recorderPreparing = true
        finishAfterPrepare = false
        recorder?.prepare(videoFormat: outputVideoFormatDescription, transform: (), videoSettings: videoSettings, audioFormat: outputAudioFormatDescription, audioSettings: audioSettings)
    }

    private func finishSegment() {
        finishPending = true
        if recorderPreparing {
            finishAfterPrepare = true
        } else {
            recorder?.finish()
        }
    }

    public func pause() {
        VideoRecorderPipeline.queue.async {
            guard !self.isPaused, self.renderingEnabled, !(self.recorderPreparing && self.segments.isEmpty) else {
                return
            }
            self.isPaused = true
            self.renderingEnabled = false
            self.finishSegment()
        }
    }

    public func resume() {
        VideoRecorderPipeline.queue.async {
            guard self.isPaused, !self.finishPending else {
                return
            }
            self.clearComposedURL()
            self.liveUploading = nil

            let next = temporaryMediaPath("video_message_part", "mp4")
            self.derivedFiles.append(next)
            let nextURL = URL(fileURLWithPath: next)
            self.currentURL = nextURL
            self.recorder = self.makeWriter(url: nextURL)
            self.configureRecorderTracks()

            self.isPaused = false
            self.renderingEnabled = true
            self.status = .recording
        }
    }

    private func finishWithComposedResult() {
        self.composedRecording { [weak self] result in
            guard let self, !self.isDiscarded, case .stoppingRecording = self.status else { return }
            guard let (path, duration) = result, let resultDuration = Int(exactly: ceil(duration)), resultDuration > 0 else {
                self.status = .failed
                return
            }
            let isOriginalFile = self.segments == [self.url]
            if isOriginalFile {
                self.liveUploading?.fileDidChangedSize(true)
            }
            if !self.isDiscarded {
                self.sentPath = path
            }
            self.status = .finishRecording(path: path, duration: resultDuration, id: isOriginalFile ? self.liveUploading?.id : nil, thumb: self.thumbnail)
        }
    }

    private func removeUnlessSent(_ path: String) {
        guard path != self.sentPath else {
            return
        }
        removeFile(at: path)
    }

    private func clearComposedURL() {
        compositionRequestId = UUID()
        composeDisposable.set(nil)
        if let composedFile = self.composedFile {
            removeUnlessSent(composedFile)
            self.composedFile = nil
        }
    }

    private func removeSegmentFiles() {
        clearComposedURL()
        for derived in derivedFiles {
            removeUnlessSent(derived)
        }
        derivedFiles = []
    }

    private func removeAllFiles() {
        removeSegmentFiles()
        removeUnlessSent(self.path)
    }

    public func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let exportDisposable = MetaDisposable()
            let cancelled = Atomic(value: false)
            VideoRecorderPipeline.queue.async {
                guard !cancelled.with({ $0 }), !self.isDiscarded, self.isPaused else {
                    subscriber.putNext(false)
                    subscriber.putCompletion()
                    return
                }
                self.composedRecording { [weak self] result in
                    guard let self else {
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                        return
                    }
                    guard let (path, _) = result else {
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                        return
                    }
                    guard !cancelled.with({ $0 }), !self.isDiscarded, self.isPaused else {
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                        return
                    }
                    exportDisposable.set(exportTrimmedVideo(path: path, range: range).start(next: { output in
                        VideoRecorderPipeline.queue.async {
                            guard !cancelled.with({ $0 }), !self.isDiscarded, self.isPaused else {
                                output?.discard()
                                subscriber.putNext(false)
                                subscriber.putCompletion()
                                return
                            }
                            if let output, let outputPath = output.takePath() {
                                self.removeSegmentFiles()
                                self.derivedFiles.append(outputPath)
                                self.segments = [URL(fileURLWithPath: outputPath)]
                                self.completedDuration = output.duration
                                self.liveUploading = nil
                                self.status = .paused(info: ChatRecordingPreviewData(path: outputPath, duration: self.completedDuration, waveform: nil, thumb: self.thumbnail))
                                subscriber.putNext(true)
                            } else {
                                subscriber.putNext(false)
                            }
                            subscriber.putCompletion()
                        }
                    }))
                }
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
                exportDisposable.dispose()
            }
        }
    }

    private func composedRecording(_ completion: @escaping ((String, Double)?) -> Void) {
        let requestId = UUID()
        self.compositionRequestId = requestId
        self.composeDisposable.set(nil)
        let segments = self.segments
        guard !self.isDiscarded, !segments.isEmpty else {
            completion(nil)
            return
        }
        if segments.count == 1, let single = segments.first {
            guard let duration = recordingVideoDuration(MediaRecorderHooks.shared.makeVideoAsset?(single)) else {
                completion(nil)
                return
            }
            completion((single.path, duration))
            return
        }
        guard let composition = recordingVideoComposition(segments) else {
            completion(nil)
            return
        }
        let request = MetaDisposable()
        composeDisposable.set(request)
        request.set((passthroughExport(asset: composition) |> then(.single(nil)) |> take(1)).start(next: { [weak self] output in
            VideoRecorderPipeline.queue.async {
                guard let self else {
                    output?.discard()
                    return
                }
                guard self.compositionRequestId == requestId else {
                    output?.discard()
                    return
                }
                guard !self.isDiscarded, self.segments == segments else {
                    output?.discard()
                    completion(nil)
                    return
                }
                guard let output, output.duration.isFinite, output.duration > 0,
                    Int(exactly: ceil(output.duration)) != nil, let outputPath = output.takePath() else {
                    output?.discard()
                    completion(nil)
                    return
                }
                self.clearComposedURL()
                self.composedFile = outputPath
                completion((outputPath, output.duration))
            }
        }))
    }

    deinit {
        VideoRecorderPipeline.queue.sync {
            stopCapture(keepingAlive: nil)
            removeAllFiles()
        }
        composeDisposable.dispose()
    }

    public func stop() {
        VideoRecorderPipeline.queue.async {
            switch self.status {
            case .stoppingRecording, .finishRecording, .stopped, .failed:
                return
            default:
                break
            }
            self.status = .stoppingRecording
            self.capture?.stopSamples()
            if self.finishPending {
                return
            }
            if self.isPaused {
                if self.completedDuration >= 0.5 {
                    self.finishWithComposedResult()
                } else {
                    self.dispose()
                }
                return
            }

            if self.completedDuration + self.currentSegmentDuration >= 0.5 {
                self.finishSegment()
            } else {
                self.dispose()
            }
        }
    }

    public func stopCapture(keepingAlive previewLayer: AnyObject?) {
        capture?.stopCapture(keepingAlive: previewLayer)
    }

    public func dispose() {
        VideoRecorderPipeline.queue.async {
            self.isDiscarded = true
            self.sentPath = nil
            if case .finishRecording = self.status {
                return
            }
            self.status = .stopped(thumb: self.thumbnail)
        }
    }

    public func start() {
        VideoRecorderPipeline.queue.async {
            self.status = .startingRecording
            self.capture?.start()
        }
    }
}
