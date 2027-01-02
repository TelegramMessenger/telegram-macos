import AVFoundation
import PlatformServices

enum MacVideoMessageSample {
    case video(CMSampleBuffer)
    case audio(CMSampleBuffer, Float)
    case failed(PlatformCameraFailure)
}

protocol MacVideoMessageSource: AnyObject {
    var preview: AnyObject { get }
    func start(_ receive: @escaping (MacVideoMessageSample) -> Void)
    func stop()
}

final class MacVideoMessageCapture: PlatformVideoMessageCapture {
    let side: Int
    private let source: MacVideoMessageSource
    private let queue: DispatchQueue
    private let decoration: () -> PlatformVideoMessageDecoration?
    private let notify: (PlatformVideoMessageEvent) -> Void
    private let settings: (video: [String: Any], audio: [String: Any])
    private var renderer: MacVideoMessageRenderer?
    private var audioFormat: CMFormatDescription?
    private var writer: MacVideoMessageWriter?
    private var firstFrame: CMTime?
    private var warmUp = 10, take = 0
    private var isReady = false, isWriting = false, isStopped = false, hasThumbnail = false

    init(source: MacVideoMessageSource, settings: (video: [String: Any], audio: [String: Any]), queue: DispatchQueue,
         decoration: @escaping () -> PlatformVideoMessageDecoration?, notify: @escaping (PlatformVideoMessageEvent) -> Void) {
        (self.source, self.settings, self.queue, self.decoration, self.notify) = (source, settings, queue, decoration, notify)
        side = settings.video[AVVideoWidthKey] as? Int ?? 0
    }

    deinit { stop() }

    var preview: AnyObject { source.preview }

    func start() {
        DispatchQueue.global(qos: .userInitiated).async(execute: MacVideoMessageRenderer.prepare)
        source.start { [weak self] in self?.receive($0) }
    }

    func begin(_ path: String) {
        guard let renderer, let audioFormat, !isStopped else { return }
        take += 1
        let url = URL(fileURLWithPath: path), writer = MacVideoMessageWriter(url: url) { [weak self, queue, take] event in
            queue.async {
                guard let self, take == self.take, self.writer != nil else { return }
                switch event {
                case .prepared: self.notify(.prepared)
                case .finished:
                    self.writer = nil
                    self.notify(.ended(seconds: MacVideoMessageMovies.duration(of: AVURLAsset(url: url)) ?? 0))
                case .failed:
                    (self.writer, self.isWriting) = (nil, false)
                    self.notify(.failed(.unavailable))
                }
            }
        }
        (self.writer, isWriting) = (writer, true)
        writer.prepare(videoFormat: renderer.format, videoSettings: settings.video, audioFormat: audioFormat, audioSettings: settings.audio)
    }

    func end() {
        isWriting = false
        writer?.finish()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        if isWriting {
            isWriting = false
            writer?.cancel()
            writer = nil
        }
        source.stop()
    }

    private func receive(_ sample: MacVideoMessageSample) {
        guard !isStopped else { return }
        if case let .failed(reason) = sample { return notify(.failed(reason)) }
        guard warmUp == 0 else { return warmUp -= 1 }
        switch sample {
        case let .video(buffer):
            guard let format = CMSampleBufferGetFormatDescription(buffer) else { return }
            if renderer == nil {
                renderer = MacVideoMessageRenderer(input: format, decoration: decoration())
                guard renderer != nil else { return notify(.failed(.unavailable)) }
                getReady()
            } else if isWriting, let camera = CMSampleBufferGetImageBuffer(buffer) {
                record(camera, at: CMSampleBufferGetPresentationTimeStamp(buffer))
            }
        case let .audio(buffer, level):
            audioFormat = CMSampleBufferGetFormatDescription(buffer)
            guard isWriting, let writer else { return getReady() }
            writer.append(audio: buffer)
            notify(.level(level, seconds: writer.duration))
        case .failed: break
        }
    }

    private func getReady() {
        guard !isReady, renderer != nil, audioFormat != nil else { return }
        isReady = true
        notify(.ready)
    }

    private func record(_ camera: CVPixelBuffer, at time: CMTime) {
        let elapsed = (time - (firstFrame ?? time)).seconds
        firstFrame = firstFrame ?? time
        guard let picture = renderer?.render(camera, decorationFrame: elapsed.isFinite ? Int(max(0, elapsed) * 30) : 0) else { return }
        if !hasThumbnail, let image = PlatformImage(videoFrame: picture) {
            hasThumbnail = true
            notify(.thumbnail(image))
        }
        writer?.append(picture, at: time)
    }
}

final class MacVideoMessageCamera: NSObject, MacVideoMessageSource, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let layer: AVCaptureVideoPreviewLayer
    private let queue: DispatchQueue
    private let video = AVCaptureVideoDataOutput(), audio = AVCaptureAudioDataOutput()
    private var receive: ((MacVideoMessageSample) -> Void)?
    private var losses: [PlatformObservation] = []

    init(queue: DispatchQueue) {
        self.queue = queue
        layer = AVCaptureVideoPreviewLayer(session: session)
        super.init()
        layer.videoGravity = .resizeAspectFill
    }

    var preview: AnyObject { layer }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if connection.output === audio {
            receive?(.audio(buffer, connection.audioChannels.map { ($0.averagePowerLevel + 60) / 60 }.max() ?? 0))
        } else {
            receive?(.video(buffer))
        }
    }

    func start(_ receive: @escaping (MacVideoMessageSample) -> Void) {
        guard MacCapturePermissions.authorization(.video) != .denied, MacCapturePermissions.authorization(.audio) != .denied else { return receive(.failed(.permissionDenied)) }
        guard let camera = Self.camera() else { return receive(.failed(.noCamera)) }
        let microphone = Self.microphone()
        guard microphone != nil || camera.hasMediaType(.muxed) else { return receive(.failed(.noMicrophone)) }
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
        let devices = [camera, microphone].compactMap { $0 }
        for device in devices {
            guard let input = try? AVCaptureDeviceInput(device: device) else { continue }
            if !device.supportsSessionPreset(session.sessionPreset) { session.sessionPreset = .high }
            if session.canAddInput(input) { session.addInput(input) }
        }
        video.alwaysDiscardsLateVideoFrames = false
        video.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferWidthKey as String: 500, kCVPixelBufferHeightKey as String: 500,
        ]
        self.receive = receive
        video.setSampleBufferDelegate(self, queue: queue)
        audio.setSampleBufferDelegate(self, queue: queue)
        for output in [video, audio] as [AVCaptureOutput] where session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        losses = devices.map { device in MacMicrophone.observeLoss(of: device, in: session) { [queue] in queue.async { receive(.failed(.deviceRemoved)) } } }
        session.startRunning()
        if !session.isRunning || video.connection(with: .video) == nil || audio.connection(with: .audio) == nil { receive(.failed(.unavailable)) }
    }

    func stop() {
        losses.forEach { $0.cancel() }
        losses = []
        video.setSampleBufferDelegate(nil, queue: nil)
        audio.setSampleBufferDelegate(nil, queue: nil)
        let hold = MacCameraPreview.LayerHold(layer)
        queue.async { [self] in
            receive = nil
            session.stopRunning()
            DispatchQueue.main.async { hold.layer = nil }
        }
    }

    private static func camera() -> AVCaptureDevice? {
        let connected = AVCaptureDevice.devices(for: .video).filter { $0.isConnected && !$0.isSuspended }
        let preferred = connected.isEmpty ? [] : [AVCaptureDevice.default(for: .video)].compactMap { $0 }
        return (preferred + connected).first { $0.isConnected && !$0.isSuspended && ($0.position == .front || $0.position == .unspecified) } ?? AVCaptureDevice.default(for: .muxed)
    }

    private static func microphone() -> AVCaptureDevice? {
        ([Platform.current.captureDevices.defaultMicrophone as? AVCaptureDevice].compactMap { $0 } + AVCaptureDevice.devices(for: .audio)).first { $0.isConnected && !$0.isSuspended }
    }
}
