import AVFoundation
import PlatformServices

extension AVAsset {
    var audioForTrimming: AVAssetTrack? {
        let audio = tracks(withMediaType: .audio)
        guard audio.count > 1 else { return audio.first }
        return audio.first { track in
            guard let format = track.formatDescriptions.first else { return false }
            return CMFormatDescriptionGetMediaSubType(format as! CMFormatDescription) == kAudioFormatMPEG4AAC
        } ?? audio.first
    }
}

private final class MacMovieOutput {
    private let destination: URL
    private let directory: URL
    var url: URL { directory.appendingPathComponent(destination.lastPathComponent) }

    init?(_ destination: URL) {
        let files = FileManager.default
        guard destination.isFileURL, !files.fileExists(atPath: destination.path),
              let directory = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true) else { return nil }
        self.destination = destination
        self.directory = directory
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func deliver() -> PlatformMovieFile? { PlatformMovieFile(url)?.move(to: destination) }
}

extension MacMediaEditing {
    func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool) -> PlatformVideoComposition? {
        let asset = AVURLAsset(url: url)
        guard start.isFinite, end.isFinite, let video = asset.tracks(withMediaType: .video).first,
              asset.duration.isNumeric, asset.duration > .zero else { return nil }
        let first = CMTime(seconds: max(0, start), preferredTimescale: 600)
        let last = CMTimeMinimum(CMTime(seconds: end, preferredTimescale: 600), asset.duration)
        guard last > first else { return nil }
        let clip = CMTimeRange(start: first, end: last)
        let result = AVMutableComposition()
        guard let picture = result.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        do {
            try picture.insertTimeRange(clip, of: video, at: .zero)
            picture.preferredTransform = video.preferredTransform
            if includeAudio, let audio = asset.audioForTrimming {
                let overlap = CMTimeRangeGetIntersection(clip, otherRange: audio.timeRange)
                if !overlap.isEmpty {
                    guard let sound = result.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
                    try sound.insertTimeRange(overlap, of: audio, at: overlap.start - first)
                }
            }
        } catch { return nil }
        return MacVideoComposition(asset: result)
    }

    func makeSampleReader(for composition: PlatformVideoComposition, audioChannels: Int) -> PlatformMediaSampleReader? {
        MacMediaSampleReader(composition, audioChannels: audioChannels)
    }

    func passthrough(_ composition: PlatformVideoComposition, to url: URL, completion: @escaping (URL?) -> Void) -> PlatformCancellable {
        guard let source = composition as? MacVideoComposition,
              let session = AVAssetExportSession(asset: source.asset, presetName: AVAssetExportPresetPassthrough),
              case let type = session.supportedFileTypes.contains(.mp4) ? AVFileType.mp4 : .mov, session.supportedFileTypes.contains(type),
              let output = MacMovieOutput(type == .mp4 ? url : url.deletingPathExtension().appendingPathExtension("mov")) else {
            completion(nil)
            return PlatformBlockObservation {}
        }
        session.outputURL = output.url
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        session.exportAsynchronously {
            completion(session.status == .completed ? output.deliver()?.url : nil)
        }
        return PlatformBlockObservation {
            if session.status == .waiting || session.status == .exporting { session.cancelExport() }
        }
    }

    func transcode(_ composition: PlatformVideoComposition, to url: URL, videoBitRate: Int, audio: PlatformAACEncoderConfiguration, completion: @escaping (Bool) -> Void) -> PlatformCancellable {
        guard let job = MacMediaTranscode(composition, url: url, videoBitRate: videoBitRate, audio: audio, completion: completion) else {
            completion(false)
            return PlatformBlockObservation {}
        }
        job.start()
        return PlatformBlockObservation { job.cancel() }
    }
}

private final class MacMediaSampleReader: PlatformMediaSampleReader {
    private let reader: AVAssetReader
    private let video: AVAssetReaderVideoCompositionOutput
    private let audio: AVAssetReaderAudioMixOutput?
    private let lock = NSLock()
    private var reads = 0
    private var cancelled = false
    let frameRate: Double
    var hasAudio: Bool { audio != nil }
    var failed: Bool { lock.withLock { cancelled } || reader.status == .failed || reader.status == .cancelled }

    init?(_ composition: PlatformVideoComposition, audioChannels: Int) {
        guard let source = composition as? MacVideoComposition, let reader = try? AVAssetReader(asset: source.asset) else { return nil }
        let tracks = source.asset.tracks(withMediaType: .video)
        guard let first = tracks.first, (1 ... 2).contains(audioChannels) else { return nil }
        let video = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        video.videoComposition = source.videoComposition
        video.alwaysCopiesSampleData = false
        guard reader.canAdd(video) else { return nil }
        reader.add(video)
        self.reader = reader
        self.video = video
        frameRate = Double(first.nominalFrameRate)
        let sound = source.asset.tracks(withMediaType: .audio)
        if sound.isEmpty {
            audio = nil
        } else {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = audioChannels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            let output = AVAssetReaderAudioMixOutput(audioTracks: sound, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: audioChannels,
                AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
            ])
            output.audioMix = source.audioMix
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            audio = output
        }
    }

    func start() -> Bool { reader.startReading() }

    func nextSample(_ track: PlatformMediaTrack) -> AnyObject? { nextBuffer(track) }

    func nextBuffer(_ track: PlatformMediaTrack) -> CMSampleBuffer? {
        guard beginRead() else { return nil }
        defer { endRead() }
        switch track {
        case .video: return video.copyNextSampleBuffer()
        case .audio: return audio?.copyNextSampleBuffer()
        }
    }

    func cancel() {
        let idle = lock.withLock {
            defer { cancelled = true }
            return !cancelled && reads == 0
        }
        if idle { reader.cancelReading() }
    }

    private func beginRead() -> Bool {
        lock.withLock {
            guard !cancelled, reader.status == .reading else { return false }
            reads += 1
            return true
        }
    }

    private func endRead() {
        let last = lock.withLock {
            reads -= 1
            return cancelled && reads == 0
        }
        if last { reader.cancelReading() }
    }
}

private final class MacMediaTranscode {
    private let queue = DispatchQueue(label: "org.telegram.media.transcode")
    private let soundQueue = DispatchQueue(label: "org.telegram.media.transcode.sound")
    private let source: MacMediaSampleReader
    private let output: MacMovieOutput
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let lock = NSLock()
    private var cancelled = false
    private var isCancelled: Bool { lock.withLock { cancelled } }
    private var remaining = 0
    private var completion: ((Bool) -> Void)?
    private var observation: NSKeyValueObservation?

    init?(_ composition: PlatformVideoComposition, url: URL, videoBitRate: Int, audio: PlatformAACEncoderConfiguration, completion: @escaping (Bool) -> Void) {
        let size = composition.renderSize
        guard videoBitRate > 0, audio.outputSampleRate > 0, audio.bitRate > 0,
              let width = Int(exactly: size.width), let height = Int(exactly: size.height), width > 0, height > 0,
              let output = MacMovieOutput(url), let writer = try? AVAssetWriter(outputURL: output.url, fileType: .mp4) else { return nil }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC]
        ])
        guard writer.canAdd(video) else { return nil }
        writer.add(video)
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audio.outputSampleRate,
            AVNumberOfChannelsKey: audio.outputChannels, AVEncoderBitRateKey: audio.bitRate
        ])
        guard let source = MacMediaSampleReader(composition, audioChannels: audio.outputChannels), !source.hasAudio || writer.canAdd(sound) else { return nil }
        if source.hasAudio { writer.add(sound) }
        audioInput = source.hasAudio ? sound : nil
        writer.shouldOptimizeForNetworkUse = true
        self.source = source
        self.output = output
        self.writer = writer
        videoInput = video
        self.completion = completion
    }

    func start() {
        queue.async { [self] in
            guard !isCancelled, source.start(), writer.startWriting() else { return resolve(false) }
            writer.startSession(atSourceTime: .zero)
            observation = writer.observe(\.status, options: [.initial, .new]) { [weak self] writer, _ in
                if writer.status == .failed { self?.cancel() }
            }
            remaining = source.hasAudio ? 2 : 1
            pump(videoInput, .video, on: queue)
            if let audioInput { pump(audioInput, .audio, on: soundQueue) }
        }
    }

    private func pump(_ input: AVAssetWriterInput, _ track: PlatformMediaTrack, on queue: DispatchQueue) {
        var received = false
        input.requestMediaDataWhenReady(on: queue) { [weak self, weak input] in
            guard let self, let input, !self.isCancelled else { return }
            let result = self.source.drain(ready: { input.isReadyForMoreMediaData }, cancelled: { self.isCancelled || self.writer.status != .writing },
                                           next: { self.source.nextBuffer(track) }, append: { sample in
                received = received || CMSampleBufferGetNumSamples(sample) > 0
                return input.append(sample)
            })
            switch result {
            case .waiting: return
            case .failed, .cancelled: self.cancel()
            case .finished:
                guard received else { return self.cancel() }
                input.markAsFinished()
                let last = self.lock.withLock {
                    self.remaining -= 1
                    return self.remaining == 0
                }
                guard last else { return }
                self.writer.finishWriting {
                    self.queue.async { self.resolve(self.writer.status == .completed) }
                }
            }
        }
    }

    func cancel() {
        lock.withLock { cancelled = true }
        queue.async { self.resolve(false) }
    }

    private func resolve(_ success: Bool) {
        guard let completion else { return }
        self.completion = nil
        observation = nil
        if success && !isCancelled { return completion(output.deliver() != nil) }
        soundQueue.async { [self] in
            source.cancel()
            if writer.status == .writing { writer.cancelWriting() }
            completion(false)
        }
    }
}
