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

    func writer(url: URL, callbackQueue: DispatchQueue, notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageWriter {
        MacVideoMessageWriter(url: url) { event in callbackQueue.async { notify(event) } }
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
                    if type == .video { input.transform = transform as! CGAffineTransform }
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
