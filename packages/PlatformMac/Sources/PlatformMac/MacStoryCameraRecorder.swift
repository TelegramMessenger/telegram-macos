import AVFoundation
import PlatformServices

final class MacStoryCameraRecorder: NSObject, PlatformCameraVideoRecorder, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private enum Phase {
        case starting
        case recording(CMTime)
        case stopping(CMTime?)

        var startedAt: CMTime? {
            switch self {
            case .starting: return nil
            case let .recording(time): return time
            case let .stopping(time): return time
            }
        }
    }

    private final class Take {
        let url: URL
        let writer: AVAssetWriter
        let maximumDuration: Double
        var video: AVAssetWriterInput?
        var audio: AVAssetWriterInput?
        var phase = Phase.starting
        var lastVideoTime: CMTime?
        var lastVideoEndTime: CMTime?
        var nextAudioTime: CMTime?
        var delivered = false

        var durationLimit: Double {
            if case .stopping = phase { return min(0.2, maximumDuration) }
            return maximumDuration
        }

        init(maximumDuration: Double) throws {
            self.maximumDuration = maximumDuration
            url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        }

        deinit {
            if !delivered {
                if writer.status == .writing { writer.cancelWriting() }
                remove()
            }
        }

        func remove() { try? FileManager.default.removeItem(at: url) }
    }

    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    var onStarted: (() -> Void)?
    var onFinished: ((URL?, Double) -> Void)?
    private let queue: DispatchQueue
    private var take: Take?

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    var hasVideoConnection: Bool { videoOutput.connection(with: .video) != nil }
    var activeOutputURL: URL? { take?.url }

    func install(in session: AnyObject, allowsAudio: Bool) {
        guard let session = session as? AVCaptureSession else { return }
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: queue)
        }
        if allowsAudio, session.canAddOutput(audioOutput) {
            session.addOutput(audioOutput)
            audioOutput.setSampleBufferDelegate(self, queue: queue)
        }
    }

    func record(maximumDuration: Double) {
        guard take == nil else { return }
        guard videoOutput.connection(with: .video)?.isActive == true else {
            onFinished?(nil, 0)
            return
        }
        var audioSettings: [String: Any]?
        if audioOutput.connection(with: .audio)?.isActive == true {
            if #available(macOS 10.15, *) {
                audioSettings = audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
            }
            audioSettings = Self.writerAudioSettings(recommended: audioSettings)
        }
        begin(audioSettings: audioSettings, maximumDuration: maximumDuration)
        if let take {
            queue.asyncAfter(deadline: .now() + 5) { [weak self, weak take] in
                guard let self, let take, self.take === take, take.phase.startedAt == nil else { return }
                self.finish()
            }
        }
    }

    static func writerAudioSettings(recommended: [String: Any]?) -> [String: Any] {
        recommended ?? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000]
    }

    func begin(audioSettings: [String: Any]?, maximumDuration: Double) {
        guard take == nil else { return }
        guard let take = try? Take(maximumDuration: maximumDuration) else {
            onFinished?(nil, 0)
            return
        }
        if let audioSettings, take.writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            if take.writer.canAdd(audio) {
                audio.expectsMediaDataInRealTime = true
                take.writer.add(audio)
                take.audio = audio
            }
        }
        self.take = take
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        if output === videoOutput { appendVideo(sampleBuffer, at: time) }
        else if output === audioOutput { appendAudio(sampleBuffer, at: time) }
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer, at time: CMTime) {
        guard let take, let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if take.video == nil {
            let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: CVPixelBufferGetWidth(image), AVVideoHeightKey: CVPixelBufferGetHeight(image)]
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            video.expectsMediaDataInRealTime = true
            guard take.writer.canAdd(video) else { finish(); return }
            take.writer.add(video)
            take.video = video
            guard take.writer.startWriting() else { finish(); return }
            take.writer.startSession(atSourceTime: time)
        }
        if let start = take.phase.startedAt, (time - start).seconds >= take.durationLimit {
            finish(at: start + CMTime(seconds: take.durationLimit, preferredTimescale: 60000))
            return
        }
        guard take.writer.status == .writing else { finish(); return }
        guard let video = take.video, video.isReadyForMoreMediaData, take.lastVideoTime.map({ time > $0 }) ?? true, let buffer = Self.retime(sampleBuffer, to: time) else { return }
        guard video.append(buffer) else {
            if take.writer.status != .writing { finish() }
            return
        }
        take.lastVideoTime = time
        let sampleDuration = CMSampleBufferGetDuration(sampleBuffer)
        take.lastVideoEndTime = sampleDuration.isNumeric && sampleDuration > .zero ? time + sampleDuration : time
        if take.phase.startedAt == nil {
            if case .stopping = take.phase { take.phase = .stopping(time) }
            else { take.phase = .recording(time) }
            onStarted?()
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, at time: CMTime) {
        guard let take, let start = take.phase.startedAt, let audio = take.audio, audio.isReadyForMoreMediaData else { return }
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        guard duration.isNumeric, duration > .zero else { return }
        let arrivalStart = time - duration
        guard take.nextAudioTime != nil || arrivalStart >= start else { return }
        let packetStart = max(take.nextAudioTime ?? start, arrivalStart)
        guard (packetStart - start).seconds < take.durationLimit, let buffer = Self.retime(sampleBuffer, to: packetStart) else { return }
        if audio.append(buffer) { take.nextAudioTime = packetStart + duration }
        else if take.writer.status != .writing { finish() }
    }

    private static func retime(_ sampleBuffer: CMSampleBuffer, to time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        timing.presentationTimeStamp = time
        timing.decodeTimeStamp = .invalid
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sampleBuffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr else { return nil }
        return copy
    }

    func stop() {
        guard let take else { return }
        if case .stopping = take.phase { return }
        let start = take.phase.startedAt
        if let start, let last = take.lastVideoTime, (last - start).seconds >= min(0.2, take.maximumDuration) { finish() }
        else {
            take.phase = .stopping(start)
            queue.asyncAfter(deadline: .now() + 0.35) { [weak self, weak take] in
                guard let self, let take, self.take === take, take.phase.startedAt != nil else { return }
                self.finish()
            }
        }
    }

    func finish(at endTime: CMTime? = nil) {
        guard let take else { return }
        self.take = nil
        guard take.writer.status == .writing, take.phase.startedAt != nil else {
            if take.writer.status == .writing { take.writer.cancelWriting() }
            take.remove()
            onFinished?(nil, 0)
            return
        }
        let start = take.phase.startedAt ?? .zero
        let end = endTime ?? take.lastVideoEndTime ?? take.lastVideoTime ?? start
        let seconds = (end - start).seconds
        if let endTime { take.writer.endSession(atSourceTime: endTime) }
        take.video?.markAsFinished()
        take.audio?.markAsFinished()
        take.writer.finishWriting { [weak self] in
            self?.queue.async { [weak self] in
                guard let self else { return }
                if take.writer.status == .completed, let onFinished = self.onFinished {
                    take.delivered = true
                    onFinished(take.url, seconds.isFinite && seconds > 0 ? seconds : 0)
                } else {
                    take.remove()
                    self.onFinished?(nil, 0)
                }
            }
        }
    }

    func cancel() {
        guard let take else { return }
        self.take = nil
        if take.writer.status == .writing { take.writer.cancelWriting() }
        take.remove()
    }
}
