import AVFoundation
import PlatformServices

final class MacVideoMessageMovies: PlatformVideoMessageMovies {
    static func audioSettings(kilobits: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVEncoderBitRateKey: kilobits * 1000, AVNumberOfChannelsKey: 1]
    }

    static func videoSettings(kilobits: Int) -> [String: Any] {
        let side = (UserDefaults.standard.object(forKey: "videoMessageSide") as? NSNumber)?.intValue ?? 300
        return [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: kilobits * 1000,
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

    func capture(videoKilobits: Int, audioKilobits: Int, on queue: DispatchQueue, decoration: @escaping () -> PlatformVideoMessageDecoration?, notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageCapture {
        MacVideoMessageCapture(source: MacVideoMessageCamera(queue: queue), settings: (Self.videoSettings(kilobits: videoKilobits), Self.audioSettings(kilobits: audioKilobits)), queue: queue, decoration: decoration, notify: notify)
    }

    static func duration(of asset: AVAsset) -> Double? {
        guard let range = asset.tracks(withMediaType: .video).first?.timeRange, range.isValid, range.start.isNumeric, range.duration.isNumeric, range.duration > .zero else { return nil }
        let seconds = asset.duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    func join(_ paths: [String], range: Range<Double>?, to path: String, completion: @escaping (Double?) -> Void) -> PlatformObservation {
        let output = URL(fileURLWithPath: path)
        guard let movie = Self.movie(paths), let session = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough), session.supportedFileTypes.contains(.mp4) else {
            completion(nil)
            return PlatformBlockObservation {}
        }
        if let range {
            let scale = max(60000, movie.duration.timescale)
            let start = CMTime(seconds: range.lowerBound, preferredTimescale: scale), end = min(CMTime(seconds: range.upperBound, preferredTimescale: scale), movie.duration)
            guard start.isNumeric, end.isNumeric, start >= .zero, end > start else {
                completion(nil)
                return PlatformBlockObservation {}
            }
            session.timeRange = CMTimeRange(start: start, end: end)
        }
        (session.outputURL, session.outputFileType, session.shouldOptimizeForNetworkUse) = (output, .mp4, true)
        session.exportAsynchronously {
            let seconds = session.status == .completed ? Self.duration(of: AVURLAsset(url: output)) : nil
            if seconds == nil { try? FileManager.default.removeItem(at: output) }
            completion(seconds)
        }
        return PlatformBlockObservation(session.cancelExport)
    }

    private static func movie(_ paths: [String]) -> AVAsset? {
        let assets = paths.map { AVURLAsset(url: URL(fileURLWithPath: $0)) }
        guard assets.count != 1 else { return duration(of: assets[0]).map { _ in assets[0] } }
        let movie = AVMutableComposition()
        for asset in assets {
            guard duration(of: asset) != nil, let video = asset.tracks(withMediaType: .video).first,
                  (try? movie.insertTimeRange(video.timeRange, of: asset, at: movie.duration)) != nil else { return nil }
        }
        return duration(of: movie).map { _ in movie }
    }
}

final class MacVideoMessageWriter {
    enum Event {
        case prepared, finished
        case failed(Error?)
    }

    private let url: URL
    private let notify: (Event) -> Void
    let queue = DispatchQueue(label: "org.telegram.movierecorder.writing", autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var recording = false
    private var elapsed = TimeInterval.nan
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var start: CMTime?

    init(url: URL, notify: @escaping (Event) -> Void) {
        self.url = url
        self.notify = notify
    }

    var duration: TimeInterval { lock.withLock { elapsed } }

    func prepare(videoFormat: CMFormatDescription, videoSettings: [String: Any], audioFormat: CMFormatDescription, audioSettings: [String: Any]) {
        queue.async {
            try? FileManager.default.removeItem(at: self.url)
            do {
                let writer = try AVAssetWriter(outputURL: self.url, fileType: .mp4)
                self.writer = writer
                func add(_ type: AVMediaType, _ format: CMFormatDescription, _ settings: [String: Any]) -> AVAssetWriterInput? {
                    guard writer.canApply(outputSettings: settings, forMediaType: type) else { return nil }
                    let input = AVAssetWriterInput(mediaType: type, outputSettings: settings, sourceFormatHint: format)
                    input.expectsMediaDataInRealTime = true
                    guard writer.canAdd(input) else { return nil }
                    writer.add(input)
                    return input
                }
                guard let video = add(.video, videoFormat, videoSettings), let audio = add(.audio, audioFormat, audioSettings), writer.startWriting() else { return self.fail(writer.error) }
                (self.video, self.audio) = (video, audio)
                self.lock.withLock { self.recording = true }
                self.notify(.prepared)
            } catch {
                self.fail(error)
            }
        }
    }

    func append(_ picture: CVPixelBuffer, at time: CMTime) {
        guard lock.withLock({ recording }) else { return }
        queue.async {
            guard let writer = self.writer, let video = self.video, let format = video.sourceFormatHint else { return }
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: picture, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
            guard let sample else { return }
            if self.start == nil {
                writer.startSession(atSourceTime: time)
                self.lock.withLock { self.start = time }
            }
            if video.isReadyForMoreMediaData, !video.append(sample) { self.fail(writer.error) }
        }
    }

    func append(audio sample: CMSampleBuffer) {
        guard let start = lock.withLock({ recording ? self.start : nil }) else { return }
        queue.async {
            guard let writer = self.writer, let input = self.audio else { return }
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

    func cancel() {
        queue.async {
            guard let writer = self.writer else { return }
            self.clear()
            if writer.status == .writing { writer.cancelWriting() }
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
