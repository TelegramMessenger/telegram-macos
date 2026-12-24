import AVFoundation
import PlatformServices

final class MacVideoMessageMovies: PlatformVideoMessageMovies {
    func audioSettings(bitrate: Int32) -> [String: Any] {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Mono
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
            AVEncoderBitRateKey: Int(bitrate) * 1000, AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        ]
    }

    func videoSettings(bitrate: Int32) -> [String: Any] {
        let side = (UserDefaults.standard.object(forKey: "videoMessageSide") as? NSNumber)?.intValue ?? 300
        return [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(bitrate) * 1000,
                AVVideoCleanApertureKey: [
                    AVVideoCleanApertureWidthKey: side, AVVideoCleanApertureHeightKey: side,
                    AVVideoCleanApertureHorizontalOffsetKey: 10, AVVideoCleanApertureVerticalOffsetKey: 10
                ],
                AVVideoPixelAspectRatioKey: [
                    AVVideoPixelAspectRatioHorizontalSpacingKey: 3, AVVideoPixelAspectRatioVerticalSpacingKey: 3
                ]
            ] as [String: Any]
        ]
    }

    func videoSide(for settings: [String: Any]?) -> Int {
        settings?[AVVideoWidthKey] as? Int ?? 0
    }

    func thumbnail(from pixelBuffer: AnyObject) -> PlatformImage? {
        guard CFGetTypeID(pixelBuffer) == CVPixelBufferGetTypeID() else { return nil }
        return PlatformImage(videoFrame: pixelBuffer as! CVPixelBuffer)
    }

    func capture(queue: DispatchQueue, receive: @escaping (PlatformVideoMessageCaptureSample) -> Void) -> PlatformVideoMessageCapture {
        MacVideoMessageCapture(queue: queue, receive: receive)
    }

    func writer(url: URL, callbackQueue: DispatchQueue, notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageWriter {
        MacVideoMessageWriter(url: url) { event in callbackQueue.async { notify(event) } }
    }
}

private final class MainReleaseBox {
    private let lock = NSLock()
    private var object: AnyObject?

    init(_ object: AnyObject?) {
        self.object = object
    }

    func releaseOnMain() {
        let released = lock.withLock {
            defer { object = nil }
            return object
        }
        withExtendedLifetime(released) {}
    }
}

final class MacVideoMessageCapture: NSObject, PlatformVideoMessageCapture, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var videoConnection: AVCaptureConnection?
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioConnection: AVCaptureConnection?
    private let queue: DispatchQueue
    private let receive: (PlatformVideoMessageCaptureSample) -> Void

    var nativeSession: AnyObject { session }

    init(queue: DispatchQueue, receive: @escaping (PlatformVideoMessageCaptureSample) -> Void) {
        self.queue = queue
        self.receive = receive
        super.init()

        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else {
            session.sessionPreset = .medium
        }

        let defAudioDevice = Platform.current.captureDevices.defaultMicrophone as? AVCaptureDevice
        let defVideoDevice = AVCaptureDevice.default(for: .video)

        var videoDevices = AVCaptureDevice.devices(for: .video).filter { $0.isConnected && !$0.isSuspended }
        var audioDevices = AVCaptureDevice.devices(for: .audio)

        if !videoDevices.isEmpty, let device = defVideoDevice {
            videoDevices.insert(device, at: 0)
        }
        if !audioDevices.isEmpty, let device = defAudioDevice {
            audioDevices.insert(device, at: 0)
        }

        let videoDevice = videoDevices.filter { $0.isConnected && !$0.isSuspended }.first { $0.position == .front || $0.position == .unspecified }
        let audioDevice = audioDevices.first { $0.isConnected && !$0.isSuspended }

        if let device = videoDevice ?? AVCaptureDevice.default(for: .muxed) {
            addInput(device)
        }
        if let audioDevice {
            addInput(audioDevice)
        }

        videoOutput.alwaysDiscardsLateVideoFrames = false
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferWidthKey as String: 500,
            kCVPixelBufferHeightKey as String: 500
        ]
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(videoOutput)

        audioOutput.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(audioOutput)

        videoConnection = videoOutput.connection(with: .video)
        audioConnection = audioOutput.connection(with: .audio)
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

    func start() {
        session.startRunning()
    }

    func stopSamples() {
        videoOutput.setSampleBufferDelegate(nil, queue: nil)
        audioOutput.setSampleBufferDelegate(nil, queue: nil)
    }

    func stopCapture(keepingAlive preview: AnyObject?) {
        let session = self.session
        let retained = MainReleaseBox(preview)
        queue.async {
            session.stopRunning()
            DispatchQueue.main.async {
                retained.releaseOnMain()
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if connection == videoConnection {
            guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            receive(.video(formatDescription: formatDescription, pixelBuffer: pixelBuffer, presentationTime: presentationTime, presentationSeconds: CMTimeGetSeconds(presentationTime)))
        } else if connection == audioConnection {
            let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer)
            let audioLevels = connection.audioChannels.map { $0.averagePowerLevel }
            receive(.audio(formatDescription: formatDescription, sampleBuffer: sampleBuffer, audioLevels: audioLevels))
        }
    }
}

final class MacVideoMessageWriter: PlatformVideoMessageWriter {
    private let url: URL
    private let notify: (PlatformVideoMessageEvent) -> Void
    let queue = DispatchQueue(label: "org.telegram.movierecorder.writing", autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var recording = false
    private var elapsed = TimeInterval.nan
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var start: CMTime?

    init(url: URL, notify: @escaping (PlatformVideoMessageEvent) -> Void) {
        self.url = url
        self.notify = notify
    }

    var duration: TimeInterval { lock.withLock { elapsed } }

    func prepare(videoFormat: AnyObject?, transform: Any, videoSettings: [String: Any]?, audioFormat: AnyObject?, audioSettings: [String: Any]?) {
        queue.async {
            try? FileManager.default.removeItem(at: self.url)
            do {
                let writer = try AVAssetWriter(outputURL: self.url, fileType: .mp4)
                self.writer = writer
                func add(_ type: AVMediaType, _ format: AnyObject, _ settings: [String: Any]?) -> AVAssetWriterInput? {
                    guard writer.canApply(outputSettings: settings, forMediaType: type) else { return nil }
                    let input = AVAssetWriterInput(mediaType: type, outputSettings: settings, sourceFormatHint: (format as! CMFormatDescription))
                    input.expectsMediaDataInRealTime = true
                    if type == .video { input.transform = (transform as? CGAffineTransform) ?? .identity }
                    guard writer.canAdd(input) else { return nil }
                    writer.add(input)
                    return input
                }
                guard let videoFormat, let video = add(.video, videoFormat, videoSettings) else { return self.fail(writer.error) }
                self.video = video
                if let audioFormat {
                    guard let audio = add(.audio, audioFormat, audioSettings) else { return self.fail(writer.error) }
                    self.audio = audio
                }
                guard writer.startWriting() else { return self.fail(writer.error) }
                self.lock.withLock { self.recording = true }
                self.notify(.prepared)
            } catch {
                self.fail(error)
            }
        }
    }

    func append(pixelBuffer: AnyObject, presentationTime: Any) {
        guard lock.withLock({ recording }) else { return }
        queue.async {
            guard let writer = self.writer, let video = self.video, let format = video.sourceFormatHint else { return }
            let time = presentationTime as! CMTime
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer as! CVPixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
            guard let sample else { return }
            if self.start == nil {
                writer.startSession(atSourceTime: time)
                self.lock.withLock { self.start = time }
            }
            if video.isReadyForMoreMediaData, !video.append(sample) { self.fail(writer.error) }
        }
    }

    func append(audio: AnyObject) {
        guard let start = lock.withLock({ recording ? self.start : nil }) else { return }
        queue.async {
            guard let writer = self.writer, let input = self.audio else { return }
            let sample = audio as! CMSampleBuffer
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            let duration = CMSampleBufferGetDuration(sample)
            let end = duration.value > 0 ? time + duration : time
            self.lock.withLock { self.elapsed = (end - start).seconds }
            if input.isReadyForMoreMediaData, !input.append(sample) { self.fail(writer.error) }
        }
    }

    func finish() {
        queue.async {
            guard let writer = self.writer else { return }
            self.clear()
            if self.start == nil {
                writer.cancelWriting()
                self.notify(.finished)
            } else {
                writer.finishWriting {
                    if let error = writer.error {
                        self.queue.async { self.fail(error) }
                    } else {
                        self.notify(.finished)
                    }
                }
            }
        }
    }

    private func clear() {
        lock.withLock { recording = false }
        video = nil
        audio = nil
        writer = nil
    }

    private func fail(_ error: Error?) {
        clear()
        try? FileManager.default.removeItem(at: url)
        notify(.failed(error))
    }
}

final class MacVideoEncoder: PlatformVideoEncoder {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let configuration: PlatformVideoEncoderConfiguration
    private var observation: NSKeyValueObservation?
    private var completion: ((Bool) -> Void)?
    private var started = false
    private var resolved = false
    private var finishing = false
    private var timeline = PlatformVideoEncodingTimeline()

    init?(_ configuration: PlatformVideoEncoderConfiguration) {
        self.configuration = configuration
        guard let writer = try? AVAssetWriter(outputURL: configuration.output, fileType: .mp4) else { return nil }
        self.writer = writer
        let codec: AVVideoCodecType = configuration.codec == .h264 ? .h264 : .hevc
        var settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: configuration.width,
            AVVideoHeightKey: configuration.height
        ]
        if configuration.codec == .h264 {
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: configuration.bitRate,
                AVVideoMaxKeyFrameIntervalKey: configuration.keyFrameInterval
            ]
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        guard writer.canAdd(input) else { return nil }
        self.input = input
        self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
    }

    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool,
               next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        guard !started, !resolved else { return }
        started = true
        completion = completed
        guard !cancelled(), writer.startWriting(), writer.status == .writing else { return resolve(false) }
        writer.startSession(atSourceTime: .zero)
        observation = writer.observe(\.status, options: [.new]) { [weak self] _, _ in
            queue.async { [weak self] in
                guard let self else { return }
                if self.writer.status == .failed || self.writer.status == .cancelled { self.resolve(false) }
            }
        }
        input.requestMediaDataWhenReady(on: queue) { [weak self] in
            guard let self, !self.finishing else { return }
            while !self.resolved && self.input.isReadyForMoreMediaData {
                guard !cancelled(), self.writer.status == .writing else { return self.resolve(false) }
                let frame = autoreleasepool(invoking: next)
                guard !cancelled(), !self.resolved else { return self.resolve(false) }
                switch frame {
                case let .image(image, time):
                    guard let buffer = image.opaquePixelBuffer, self.append(buffer, at: time) else { return self.resolve(false) }
                case let .finished(time):
                    let end = CMTime(value: time.ticks, timescale: time.timescale)
                    guard self.timeline.finish(time) else { return self.resolve(false) }
                    self.finishing = true
                    self.input.markAsFinished()
                    self.writer.endSession(atSourceTime: end)
                    self.writer.finishWriting { [weak self] in
                        queue.async { [weak self] in
                            guard let self else { return }
                            self.resolve(!cancelled() && self.writer.status == .completed && self.writer.error == nil)
                        }
                    }
                    return
                case .failed:
                    return self.resolve(false)
                }
            }
        }
    }

    private func append(_ buffer: CVPixelBuffer, at time: PlatformVideoTime) -> Bool {
        guard CVPixelBufferGetWidth(buffer) == configuration.width, CVPixelBufferGetHeight(buffer) == configuration.height else { return false }
        let timestamp = CMTime(value: time.ticks, timescale: time.timescale)
        guard timeline.append(time) else { return false }
        return adaptor.append(buffer, withPresentationTime: timestamp)
    }

    func cancel() { resolve(false) }

    private func resolve(_ success: Bool) {
        guard !resolved else { return }
        resolved = true
        observation = nil
        if !success {
            timeline.cancel()
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: configuration.output)
        }
        let callback = completion
        completion = nil
        callback?(success)
    }

    deinit {
        if writer.status == .writing { writer.cancelWriting() }
        if !resolved || writer.status != .completed { try? FileManager.default.removeItem(at: configuration.output) }
    }
}

final class MacVideoFileExport: PlatformVideoFileExport {
    private let session: AVAssetExportSession
    private(set) var duration: Double?

    init?(_ request: PlatformVideoFileExportRequest) {
        guard let asset = request.asset as? AVAsset, let composition = request.composition as? AVVideoComposition,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality),
              session.supportedFileTypes.contains(.mp4) else { return nil }
        let start = CMTime(value: request.startTime.ticks, timescale: request.startTime.timescale)
        let end = CMTime(value: request.endTime.ticks, timescale: request.endTime.timescale)
        guard start.isNumeric, end.isNumeric, end > start else { return nil }
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.outputURL = request.output
        session.videoComposition = composition
        session.timeRange = CMTimeRange(start: start, end: end)
        if #available(macOS 10.14, *) { session.fileLengthLimit = request.maximumBytes }
        self.session = session
    }

    var progress: Double { Double(session.progress) }

    func start(completed: @escaping (Bool) -> Void) {
        let session = self.session
        session.exportAsynchronously {
            var success = session.status == .completed && session.error == nil
            if success, let url = session.outputURL {
                let asset = AVURLAsset(url: url)
                let duration = asset.duration.seconds
                success = duration.isFinite && duration > 0 && !asset.tracks(withMediaType: .video).isEmpty
                if success { self.duration = duration }
            } else {
                success = false
            }
            completed(success)
        }
    }

    func cancel() { session.cancelExport() }
}

final class MacVideoEditSession: PlatformVideoEditSession {
    private let holder: AVAsset
    private let asset: AVMutableComposition
    private let track: AVMutableCompositionTrack
    private let item: AVPlayerItem
    private let player: AVPlayer
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    init?(url: URL) {
        let holder = AVURLAsset(url: url)
        guard let source = holder.tracks(withMediaType: .video).first,
              source.timeRange.duration.isNumeric, source.timeRange.duration > .zero else { return nil }
        let asset = AVMutableComposition()
        guard let track = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        do {
            try track.insertTimeRange(source.timeRange, of: source, at: .zero)
        } catch { return nil }
        track.preferredTransform = source.preferredTransform
        self.holder = holder
        self.asset = asset
        self.track = track
        item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)
    }

    var duration: Double { asset.duration.seconds }
    var naturalSize: CGSize { track.naturalSize }
    var transform: AffineTransform {
        let t = track.preferredTransform
        return AffineTransform(m11: t.a, m12: t.b, m21: t.c, m22: t.d, tX: t.tx, tY: t.ty)
    }
    var nativeAsset: AnyObject { asset }

    func composition(size: CGSize, transform: AffineTransform) -> AnyObject? {
        guard asset.duration.isNumeric, asset.duration > .zero else { return nil }
        let composition = AVMutableVideoComposition()
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(CGAffineTransform(a: transform.m11, b: transform.m12, c: transform.m21, d: transform.m22, tx: transform.tX, ty: transform.tY), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    func configurePlayback(composition: AnyObject) -> Bool {
        guard let composition = composition as? AVVideoComposition else { return false }
        item.videoComposition = composition
        return true
    }

    func playbackLayer() -> AnyObject? {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        return layer
    }

    func seek(time: PlatformVideoTime, end: PlatformVideoTime) {
        stop()
        item.forwardPlaybackEndTime = CMTime(value: end.ticks, timescale: end.timescale)
        player.seek(to: CMTime(value: time.ticks, timescale: time.timescale), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.032, preferredTimescale: 1_000_000_000), queue: .main) { time in
            if time.isNumeric { progress(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in ended() }
        player.play()
    }

    func stop() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    func thumbnail(composition: AnyObject, time: PlatformVideoTime, maximumSize: CGSize) -> PlatformImage? {
        guard let composition = composition as? AVVideoComposition else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = maximumSize
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.videoComposition = composition
        guard let image = try? generator.copyCGImage(at: CMTime(value: time.ticks, timescale: time.timescale), actualTime: nil) else { return nil }
        return PlatformImage(image)
    }

    deinit { stop() }
}
