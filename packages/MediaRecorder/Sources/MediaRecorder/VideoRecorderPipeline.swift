import Foundation; import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import OnDeviceSpeech
import FeatureNavigation
import ObjcUtils
import PlatformServices
import AVFoundation

public typealias VideoCameraRecordingStatus = VideoRecordingStatus<CGImage>

public protocol VideoCameraGLRenderer: AnyObject {
    var outputFormatDescription: CMFormatDescription? { get }
    var decorationFrame: Int { get set }
    func setDecorationWatermark(_ watermark: CGImage, planeFrames: CGImage, planeFrameCount: Int)
    func prepareForInput(with inputFormatDescription: CMFormatDescription, outputRetainedBufferCountHint: Int) -> Bool
    func renderPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer?
}

public protocol VideoCameraMovieRecorderDelegate: AnyObject {
    func movieRecorderDidFinishPreparing(_ recorder: any VideoCameraMovieRecorder)
    func movieRecorder(_ recorder: any VideoCameraMovieRecorder, didFailWithError _: Error?)
    func movieRecorderDidFinishRecording(_ recorder: any VideoCameraMovieRecorder)
}

public protocol VideoCameraMovieRecorder: AnyObject {
    func addAudioTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, settings: [AnyHashable: Any]?)
    func addVideoTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, transform: CGAffineTransform, settings: [AnyHashable: Any]?)
    func prepareToRecord()
    func appendVideoPixelBuffer(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime)
    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer)
    func finishRecording()
    func videoDuration() -> TimeInterval
}

private let videoCameraRetainedBufferCount:Int = 16;

private let roundVideoPlaneFrameCount = 27

private let roundVideoDecorationQueue = Queue(name: "org.telegram.InstantVideoDecoration", qos: .userInitiated)

private let roundVideoDecorationBudget: TimeInterval = 1.5

private func roundVideoDecoration(deadline: CFAbsoluteTime) -> (watermark: CGImage, planeFrames: CGImage)? {
    guard let watermark = TelegramVectorIcons.named("RoundVideoCorner")?.cgImage else {
        return nil
    }
    guard let data = LoomAssets.data("PlaneLogoPlain"), let animation = LottieRenderHooks.shared.makeRendererFromData(data, nil, 5 * 1024 * 1024) else {
        return nil
    }
    let frameSize = 68
    let bytesPerRow = frameSize * 4
    let frameByteCount = bytesPerRow * frameSize
    var bytes = Data(capacity: frameByteCount * roundVideoPlaneFrameCount)
    for index in 0 ..< roundVideoPlaneFrameCount {
        let remaining = deadline - CFAbsoluteTimeGetCurrent()
        var frame = [UInt8](repeating: 0, count: frameByteCount)
        guard remaining > 0, animation.renderFrameWaiting(with: Int32(index * 2), pixels: &frame, width: Int32(frameSize), height: Int32(frameSize), bytesPerRow: Int32(bytesPerRow), timeout: remaining) else {
            return nil
        }
        bytes.append(contentsOf: frame)
    }
    let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    guard let provider = CGDataProvider(data: bytes as CFData), let planeFrames = CGImage(width: frameSize, height: frameSize * roundVideoPlaneFrameCount, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
        return nil
    }
    return (watermark, planeFrames)
}

public class VideoRecorderPipeline : NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, VideoCameraMovieRecorderDelegate, AVCaptureAudioDataOutputSampleBufferDelegate  {
    
    
    public func movieRecorderDidFinishPreparing(_ recorder: any VideoCameraMovieRecorder) {
        VideoRecorderPipeline.queue.async {
            guard recorder === self.recorder else { return }
            self.recorderPreparing = false
            if self.finishAfterPrepare {
                self.finishAfterPrepare = false
                self.recorder?.finishRecording()
            }
        }
    }
    
    public func movieRecorder(_ recorder: any VideoCameraMovieRecorder, didFailWithError _: Error?) {
        guard recorder === self.recorder, !isDiscarded else { return }
        recorderPreparing = false
        finishAfterPrepare = false
        finishPending = false
        status = .failed
    }
    
    public func movieRecorderDidFinishRecording(_ recorder: any VideoCameraMovieRecorder) {
        VideoRecorderPipeline.queue.async {
            guard recorder === self.recorder, self.finishPending, !self.isDiscarded else { return }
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
    
    
    
    private let videoOutput = AVCaptureVideoDataOutput()
    private var videoConnection:AVCaptureConnection?
    private var videoDevice: AVCaptureDevice?
    
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioConnection:AVCaptureConnection?

    
    private var outputVideoFormatDescription: CMFormatDescription?
    private var outputAudioFormatDescription: CMFormatDescription?
    
    public private(set) var thumbnail:CGImage?
    
    public let session: AVCaptureSession = AVCaptureSession()
    
    public let config: VideoMessageConfig
    public private(set) var encodedSide = 0
    
    private var status: VideoCameraRecordingStatus = .idle {
        didSet {
            statePromise.set(status)
        }
    }
    
    public let statePromise:ValuePromise<VideoCameraRecordingStatus> = ValuePromise(.idle, ignoreRepeated: true)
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
    private let decoration: Atomic<(watermark: CGImage, planeFrames: CGImage)?> = Atomic(value: nil)
    private var renderingEnabled: Bool = false

    private var recorder: (any VideoCameraMovieRecorder)?
    
    
    private let path: String
    private let url:URL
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
        let duration = recorder?.videoDuration() ?? 0
        return duration.isNaN ? 0 : duration
    }
    
    private var decorationStartTime: CMTime?

    static let queue: Queue = Queue(name: "org.telegram.InstantVideoQueue")
    
    private let startRecordAfterAudioBuffer:Atomic<Bool> = Atomic(value: false)
    private var pipelineSetupFailed: Bool = false

    public static let videoMessageMaxDuration: Double = 60

    private var liveUploading: PreUploadManager?
    public init(path: String, config: VideoMessageConfig, liveUploading: PreUploadManager?) {
        self.path = path
        let url = URL(fileURLWithPath: path)
        self.url = url
        self.currentURL = url
        self.liveUploading = liveUploading
        self.config = config
        self.renderer = MediaRecorderHooks.shared.makeVideoCameraGLRenderer?()
        super.init()
        
        recorder = MediaRecorderHooks.shared.makeVideoCameraMovieRecorder?(url, self, VideoRecorderPipeline.queue.queue)
        
        let decoration = self.decoration
        let deadline = CFAbsoluteTimeGetCurrent() + roundVideoDecorationBudget
        roundVideoDecorationQueue.async {
            if CFAbsoluteTimeGetCurrent() < deadline, let value = roundVideoDecoration(deadline: deadline) {
                _ = decoration.swap(value)
            }
        }
        
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else {
            session.sessionPreset = .medium
        }
        
        let defAudioDevice = Platform.current.captureDevices.defaultMicrophone as? AVCaptureDevice
        let defVideoDevice = AVCaptureDevice.default(for: .video)
        
        
        var videoDevices = AVCaptureDevice.devices(for: .video).filter({ $0.isConnected && !$0.isSuspended })
        var audioDevices = AVCaptureDevice.devices(for: .audio)

        if !videoDevices.isEmpty, let device = defVideoDevice {
            videoDevices.insert(device, at: 0)
        }
        if !audioDevices.isEmpty, let device = defAudioDevice {
            audioDevices.insert(device, at: 0)
        }
            
        let videoDevice = videoDevices.filter({ $0.isConnected && !$0.isSuspended }).first(where: { $0.position == .front || $0.position == .unspecified })
        
        let audioDevice = audioDevices.first(where: { $0.isConnected && !$0.isSuspended})

        self.videoDevice = videoDevice ?? AVCaptureDevice.default(for: .muxed)
        if let device = self.videoDevice {
            addInput(device)
        }
        if let audioDevice {
            addInput(audioDevice)
        }

        videoOutput.alwaysDiscardsLateVideoFrames = false

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferWidthKey as String: 500, kCVPixelBufferHeightKey as String: 500]
        
        videoOutput.setSampleBufferDelegate(self, queue: VideoRecorderPipeline.queue.queue)
        session.addOutput(videoOutput)

        audioOutput.setSampleBufferDelegate(self, queue: VideoRecorderPipeline.queue.queue)
        
        
        session.addOutput(audioOutput)
        
        
        videoConnection = videoOutput.connection(with: .video)
        audioConnection = audioOutput.connection(with: .audio)

        
        _configureFps()
    }
    
    private func _configureFps() {
        
        //let frameDuration = CMTimeMake(1, 30)
        
        if let videoDevice = videoDevice {
            _reconfigureDevice(videoDevice, with: { device in
               // device.activeVideoMaxFrameDuration = frameDuration
               // device.activeVideoMinFrameDuration = frameDuration
            })
        }
    }
    
    private func _reconfigureDevice(_ device: AVCaptureDevice, with block: (AVCaptureDevice)-> Void) {
        try? device.lockForConfiguration()
        block(device)
        device.unlockForConfiguration()
    }
    

    private func addInput(_ device: AVCaptureDevice) {
        session.beginConfiguration()
        if let input = try? AVCaptureDeviceInput(device: device) {
            if !device.supportsSessionPreset(session.sessionPreset) {
                session.sessionPreset = .high
            }
            session.addInput(input)
        }
        session.commitConfiguration()
    }

    private func setupVideoPipelineWithInputFormatDescription(_ inputFormatDescription: CMFormatDescription) {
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
    

   
    private let skip:Atomic<Int32> = Atomic(value: 0)
    
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        
        
        
        let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer);
        
        if self.skip.modify({ $0 + 1 }) < 10 {
            return
        }
        
        if connection == self.videoConnection, let formatDescription = formatDescription {
            
            if self.outputVideoFormatDescription != nil {
                self.renderVideoSampleBuffer(sampleBuffer)
            } else if !pipelineSetupFailed {
                self.setupVideoPipelineWithInputFormatDescription(formatDescription)
            }
            
            
        } else if connection == self.audioConnection {
            self.outputAudioFormatDescription = formatDescription
            
            if startRecordAfterAudioBuffer.swap(false) {
                self.startRecording()
                return
            }
            
            if isPaused {
                return
            }
            
            recorder?.appendAudioSampleBuffer(sampleBuffer)
            
            if renderingEnabled {
                let duration = completedDuration + currentSegmentDuration
                let power = connection.audioChannels.map { Float(mappingRange(Double($0.averagePowerLevel), -60, 0, 0, 1)) }.max() ?? 0
                powerAndDuration.set(.single((power, duration)))
            }
        }
        liveUploading?.fileDidChangedSize(false)
    }
    

    
    private func renderVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        var renderedPixelBuffer: CVPixelBuffer? = nil
        let timestamp: CMTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        
        if renderingEnabled, !isPaused, let sourcePixelBuffer: CVPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let decorationStartTime = self.decorationStartTime ?? timestamp
            self.decorationStartTime = decorationStartTime
            let decorationTime = CMTimeGetSeconds(CMTimeSubtract(timestamp, decorationStartTime))
            renderer?.decorationFrame = decorationTime.isFinite ? Int(max(0, decorationTime) * 30) : 0

            renderedPixelBuffer = renderer?.renderPixelBuffer(sourcePixelBuffer)
            
        }
        if let renderedPixelBuffer = renderedPixelBuffer {
            if thumbnail == nil {
                if let thumb = pixelBufferCGImage(renderedPixelBuffer) {
                    status = .madeThumbnail(thumb)
                    thumbnail = thumb
                }
            }
            recorder?.appendVideoPixelBuffer(renderedPixelBuffer, withPresentationTime: timestamp)
        }
        
    }

    private func pixelBufferCGImage(_ imageBuffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(imageBuffer, CVPixelBufferLockFlags.readOnly)
        let baseAddress = CVPixelBufferGetBaseAddress(imageBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(imageBuffer)
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bitmapInfo: UInt32 = CGBitmapInfo.byteOrder32Little.rawValue
        bitmapInfo |= CGImageAlphaInfo.premultipliedFirst.rawValue & CGBitmapInfo.alphaInfoMask.rawValue
        let context = CGContext(data: baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo)
        let quartzImage = context?.makeImage()
        CVPixelBufferUnlockBaseAddress(imageBuffer, CVPixelBufferLockFlags.readOnly)
        return quartzImage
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
        let audioSettings = MediaRecorderHooks.shared.videoMessageAudioSettings?(Int32(config.audioBitrate))
        recorder?.addAudioTrack(withSourceFormatDescription: outputAudioFormatDescription, settings: audioSettings)
        let videoSettings = MediaRecorderHooks.shared.videoMessageVideoSettings?(Int32(config.videoBitrate))
        encodedSide = videoSettings?[AVVideoWidthKey] as? Int ?? 0
        recorder?.addVideoTrack(withSourceFormatDescription: outputVideoFormatDescription, transform: CGAffineTransform.identity, settings: videoSettings)
        
        recorderPreparing = true
        finishAfterPrepare = false
        recorder?.prepareToRecord()
    }
    
    private func finishSegment() {
        finishPending = true
        if recorderPreparing {
            finishAfterPrepare = true
        } else {
            recorder?.finishRecording()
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
            self.recorder = MediaRecorderHooks.shared.makeVideoCameraMovieRecorder?(nextURL, self, VideoRecorderPipeline.queue.queue)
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
            self.videoOutput.setSampleBufferDelegate(nil, queue: nil)
            self.audioOutput.setSampleBufferDelegate(nil, queue: nil)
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
        VideoRecorderPipeline.stopRunning(session, keepingAlive: previewLayer)
    }

    static func stopRunning(_ session: AVCaptureSession, keepingAlive previewLayer: AnyObject?) {
        let retainedLayer = Atomic<AnyObject?>(value: previewLayer)
        queue.async {
            session.stopRunning()
            DispatchQueue.main.async {
                withExtendedLifetime(retainedLayer.swap(nil)) {}
            }
        }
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
            self.session.startRunning()
        }
    }
}
