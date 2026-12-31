import Foundation

public struct PlatformMovieEncoders {
    public let picture: (PlatformH264EncoderConfiguration) -> PlatformH264Encoder?
    public let sound: (PlatformAACEncoderConfiguration) -> PlatformAACEncoder?
    public let sample: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject

    public init(picture: @escaping (PlatformH264EncoderConfiguration) -> PlatformH264Encoder?, sound: @escaping (PlatformAACEncoderConfiguration) -> PlatformAACEncoder?,
                sample: @escaping (PlatformVideoFrame, PlatformVideoTime) -> AnyObject) {
        (self.picture, self.sound, self.sample) = (picture, sound, sample)
    }
}

public final class PortableMovieWriter: PlatformMovieWriter {
    private enum State { case open, finishing, failed, cancelled, written }

    private static let timescale: Int32 = 90_000
    private static let videoBitRates = 100_000 ... 50_000_000
    private static let bitsPerPixel = 3
    private static let soundRates = [32_000, 44_100, 48_000]
    private static let soundPacket: Int64 = 1024
    private static let heldSounds = 3
    private static let maximumSounds = 64
    private static let firstStall = 0.05
    private static let stall = 2.0
    private static let baselineProfile: UInt8 = 66
    private static let reorderedFrames = 2
    private static let readerStall = 0.02
    private static let headerFrameRate = (whole: 60.0, growing: 240.0)

    private let url: URL
    private let destination: URL?
    private let growth: ((Int64, Int64) -> Void)?
    private let format: PlatformMovieFormat
    private let size: (width: Int, height: Int)
    private let sample: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject
    private let pictures: PlatformH264Encoder
    private let sounds: PlatformAACEncoder?
    private let soundRate: Int
    private let soundBitRate: Int
    private let queue = DispatchQueue(label: "PlatformServices.movie-writer", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSCondition()
    private var state = State.open
    private var tracks: VideoExportInterleaving
    private var lastTime: Int64?
    private var stalled: (count: Int, since: Double)?
    private var pendingSounds = 0
    private var pictureTime: Int64 = 0

    private var file: VideoExportFile?
    private var configuration: Data?
    private var timeline: VideoExportTimeline
    private var waitingPictures: [PlatformH264Frame] = []
    private var waitingSounds: [VideoExportPacket] = []
    private var lastPicture: PlatformH264Frame?
    private var soundFrames: Int64 = 0
    private var heardRate = 0.0
    private var soundPackets: Int64 = 0
    private var soundTail: [(data: Data, time: Int64)] = []

    public init?(_ url: URL, _ format: PlatformMovieFormat, _ encoders: PlatformMovieEncoders, frameRate: Double = 30, destination: URL? = nil,
                 growth: ((_ size: Int64, _ headerSize: Int64) -> Void)? = nil) {
        let isAcross = format.look.turn == .quarter || format.look.turn == .threeQuarters
        guard url.isFileURL, PlatformVideoFrame.bytes(width: format.width, height: format.height) > 0,
              (1 ... 2).contains(format.soundChannels), format.soundRate.map({ (8_000 ... 192_000).contains($0) }) ?? true else { return nil }
        let shown = isAcross ? (width: format.height, height: format.width) : (width: format.width, height: format.height)
        let size = growth == nil ? PlatformH264EncoderConfiguration.size(nearest: shown.width, shown.height) : shown
        let usual = size.width * size.height * Self.bitsPerPixel
        let asked = format.videoKilobits.map { $0.multipliedReportingOverflow(by: 1000) }.map { $0.overflow ? Int.max : $0.partialValue } ?? usual
        let bitRate = min(max(asked, Self.videoBitRates.lowerBound), Self.videoBitRates.upperBound)
        soundRate = format.soundRate.flatMap { Self.soundRates.contains($0) ? $0 : nil } ?? 48_000
        soundBitRate = min(max(format.audioKilobits ?? 96 * format.soundChannels, 32), 320) * 1000
        guard let pictures = encoders.picture(PlatformH264EncoderConfiguration(
            width: size.width, height: size.height, frameRate: frameRate, keyFrameInterval: format.keyFrameInterval, bitRate: bitRate, timescale: Self.timescale,
            cancellation: format.cancellation
        )) else { return nil }
        if format.soundRate != nil {
            guard let sounds = encoders.sound(PlatformAACEncoderConfiguration(outputSampleRate: soundRate, outputChannels: format.soundChannels, bitRate: soundBitRate, cancellation: format.cancellation)) else {
                pictures.invalidate()
                return nil
            }
            self.sounds = sounds
        } else {
            sounds = nil
        }
        (self.url, self.format, self.size, self.pictures, sample) = (url, format, size, pictures, encoders.sample)
        (self.destination, self.growth) = (destination, growth)
        timeline = VideoExportTimeline(timescale: Self.timescale, frameRate: frameRate)
        tracks = VideoExportInterleaving(frameLimit: growth == nil ? 4 : 8)
        (tracks.hasAudio, tracks.audioFinished) = (sounds != nil, sounds == nil)
        queue.setSpecific(key: queueKey, value: true)
    }

    deinit {
        guard state != .written else { return }
        pictures.invalidate()
        discard()
    }

    public func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer {
        guard format.fits(frame), let ticks = time.ticks(in: Self.timescale), let soundTime = time.ticks(in: Int32(soundRate)) else { return fail() }
        let answer: PlatformMovieAnswer? = lock.withLock {
            guard state == .open else { return .failed }
            if let lastTime, ticks <= lastTime { return .written }
            guard hasRoom() else { return .skipped }
            tracks.submitFrame(at: time.seconds)
            (pictureTime, lastTime) = (soundTime, ticks)
            return nil
        }
        if let answer { return answer }
        guard let film = frame.upright.flatMap(fitted), let buffer = pictures.prepareBuffer(from: sample(film, time)),
              pictures.encode(buffer, completion: { [weak self] in self?.take($0) }) else { return fail() }
        return .written
    }

    private func fitted(_ frame: PlatformVideoFrame) -> PlatformVideoFrame? {
        guard (frame.width, frame.height) != size else { return frame }
        let scale = AffineTransform(scaleByX: CGFloat(size.width) / CGFloat(frame.width), byY: CGFloat(size.height) / CGFloat(frame.height))
        return frame.placed(by: scale, width: size.width, height: size.height)
    }

    public func append(sound: [UInt8]) -> PlatformMovieAnswer {
        let channels = format.soundChannels
        guard let sounds, let rate = format.soundRate, sound.count.isMultiple(of: 2 * channels) else { return fail() }
        guard !sound.isEmpty else { return .written }
        let answer: PlatformMovieAnswer = lock.withLock {
            guard state == .open else { return .failed }
            guard pendingSounds < Self.maximumSounds else { return .skipped }
            pendingSounds += 1
            return .written
        }
        guard answer == .written else { return answer }
        queue.async { [self] in
            defer { lock.withLock { pendingSounds -= 1 } }
            let samples = stride(from: 0, to: sound.count, by: 2).map { Float(Int16(bitPattern: UInt16(sound[$0]) | UInt16(sound[$0 + 1]) << 8)) / 32768 }
            guard let time = PlatformVideoTime(ticks: soundFrames, timescale: Int32(rate)),
                  let buffer = sounds.prepareBuffer(from: PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: time)) else { return _ = fail() }
            encode(buffer, sounds)
        }
        return .written
    }

    private func encode(_ buffer: PlatformAudioBuffer, _ sounds: PlatformAACEncoder) {
        guard isGoing else { return }
        guard let packets = sounds.encode(buffer) else { return _ = fail() }
        (soundFrames, heardRate) = (soundFrames + buffer.frameCount, buffer.sampleRate)
        keep(packets, priming: sounds.primingFrames)
        let shown = lock.withLock { pictureTime }
        let ready = soundTail.prefix(max(0, soundTail.count - Self.heldSounds)).prefix { $0.time + Self.soundPacket <= shown }.count
        for packet in soundTail.prefix(ready) { write(packet, until: .max) }
        soundTail.removeFirst(ready)
    }

    public func append(from reader: PlatformMediaSampleReader) -> Bool {
        while let track = nextTrack() {
            let answer = autoreleasepool {
                reader.drain(track, ready: { lock.withLock { accepts(track) } }, cancelled: { !isGoing }, append: { track == .video ? append(picture: $0) : append(heard: $0) })
            }
            switch answer {
            case .waiting: continue
            case .cancelled, .failed: return false
            case .finished:
                lock.withLock { if track == .video { (tracks.videoFinished, pictureTime) = (true, .max) } else { tracks.audioFinished = true } }
                if track == .audio { queue.async { [self] in endSound(at: .max) } }
            }
        }
        return isGoing
    }

    private func nextTrack() -> PlatformMediaTrack? {
        lock.withLock {
            while state == .open, !tracks.videoFinished || !tracks.audioFinished {
                if accepts(.video) { return .video }
                if accepts(.audio) { return .audio }
                let encoded = tracks.encodedFrames
                if !lock.wait(until: Date(timeIntervalSinceNow: Self.readerStall)) { tracks.raiseLimit(ifStalledSince: encoded) }
            }
            return nil
        }
    }

    private func accepts(_ track: PlatformMediaTrack) -> Bool {
        track == .video ? !tracks.videoFinished && tracks.acceptsVideo : !tracks.audioFinished && tracks.acceptsAudio
    }

    private func append(picture: AnyObject) -> Bool {
        guard let buffer = pictures.prepareBuffer(from: picture), let time = PlatformVideoTime(seconds: buffer.presentationTime, timescale: Int32(soundRate)) else { return false }
        lock.withLock {
            tracks.submitFrame(at: buffer.presentationTime)
            pictureTime = time.ticks
        }
        return pictures.encode(buffer) { [weak self] in self?.take($0) }
    }

    private func append(heard: AnyObject) -> Bool {
        guard let sounds, let buffer = sounds.prepareBuffer(from: heard) else { return false }
        lock.withLock { tracks.lastAudioTime = buffer.endTime }
        queue.async { [self] in autoreleasepool { encode(buffer, sounds) } }
        return true
    }

    public func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
        let starts: Bool? = lock.withLock {
            if state == .finishing { return nil }
            guard state == .open else { return false }
            state = .finishing
            return true
        }
        guard let starts else { return completed(false) }
        guard starts, let ticks = end.ticks(in: Self.timescale), let soundEnd = end.ticks(in: Int32(soundRate)) else {
            cancel()
            return completed(false)
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            pictures.finish()
            queue.async { completed(self.close(at: ticks, soundEnd: soundEnd)) }
        }
    }

    public func cancel() {
        let stops: Bool = lock.withLock {
            guard state != .written, state != .cancelled else { return false }
            state = .cancelled
            return true
        }
        guard stops else { return }
        pictures.invalidate()
        if DispatchQueue.getSpecific(key: queueKey) == true { discard() } else { queue.sync(execute: discard) }
    }

    private var isGoing: Bool { lock.withLock { state == .open || state == .finishing } }

    private func fail() -> PlatformMovieAnswer {
        lock.withLock { if state == .open || state == .finishing { state = .failed } }
        return .failed
    }

    private func discard() {
        file?.discard()
        file = nil
    }

    private func hasRoom() -> Bool {
        guard tracks.isEncoderFull else {
            stalled = nil
            return true
        }
        guard let stalled, stalled.count == tracks.encodedFrames else {
            stalled = (tracks.encodedFrames, PlatformClock.now)
            return false
        }
        guard PlatformClock.now - stalled.since >= (stalled.count == 0 ? Self.firstStall : Self.stall) else { return false }
        tracks.raiseLimit(ifStalledSince: stalled.count)
        self.stalled = nil
        return !tracks.isEncoderFull
    }

    private func take(_ output: PlatformH264Output) {
        lock.withLock {
            tracks.finishFrame()
            lock.signal()
        }
        switch output {
        case .dropped: break
        case .failed: _ = fail()
        case let .frame(frame): queue.async { self.add(frame) }
        }
    }

    private func add(_ frame: PlatformH264Frame) {
        guard isGoing else { return }
        if configuration == nil { configuration = frame.decoderConfiguration }
        guard file == nil else { return write(frame) }
        waitingPictures.append(frame)
        if waitingPictures.count >= VideoExportTimeline.reorderProbeCount { open() }
    }

    private func open() {
        let isBaseline = configuration.map { $0.dropFirst().first == Self.baselineProfile } ?? false
        timeline.resolve(presentationTimes: waitingPictures.map(\.presentationTime), minimumDepth: isBaseline ? 0 : Self.reorderedFrames)
        let audio = sounds.flatMap { _ in
            VideoExportTrackFormat.aac(sampleRate: soundRate, channels: format.soundChannels, bitRate: soundBitRate,
                                       configuration: Data(VideoExportTimeline.aacDecoderConfiguration(sampleRate: soundRate, channels: format.soundChannels)))
        }
        let seconds = format.expectedSeconds.map { $0.isFinite ? min(max($0, 0), 3600) : 0 } ?? 0
        let reserved = VideoExportTimeline.reservedHeaderSize(duration: seconds, frameRate: growth == nil ? Self.headerFrameRate.whole : Self.headerFrameRate.growing, audioSampleRate: soundRate)
        guard let configuration, let video = VideoExportTrackFormat.h264(width: size.width, height: size.height, timescale: Int(Self.timescale), configuration: configuration),
              let file = VideoExportFile(path: url.path, reservedHeaderSize: reserved, video: video, audio: audio, allowsHeaderAtEnd: true) else { return _ = fail() }
        self.file = file
        if let growth {
            let headerSize = file.headerSize
            file.onGrowth = { growth($0, headerSize) }
            growth(headerSize, headerSize)
        }
        let (pictures, sounds) = (waitingPictures, waitingSounds)
        (waitingPictures, waitingSounds) = ([], [])
        pictures.forEach(write)
        for packet in sounds where !file.write(packet, to: .audio) { return _ = fail() }
    }

    private func write(_ frame: PlatformH264Frame) {
        if let lastPicture { write(lastPicture, duration: 0) }
        lastPicture = frame
    }

    private func write(_ frame: PlatformH264Frame, duration: Int64) {
        let packet = VideoExportPacket(data: frame.data, presentationTime: frame.presentationTime, decodeTime: timeline.decodeTime(presentationTime: frame.presentationTime),
                                       duration: duration, isKeyframe: frame.isKeyFrame)
        if file?.write(packet, to: .video) != true { _ = fail() }
    }

    private func keep(_ packets: [Data], priming: Int64) {
        for data in packets {
            soundTail.append((data, soundPackets * Self.soundPacket - priming))
            soundPackets += 1
        }
    }

    private func write(_ sound: (data: Data, time: Int64), until end: Int64) {
        guard sound.time < end else { return }
        let duration = sound.time > end - Self.soundPacket ? end - sound.time : Self.soundPacket
        let packet = VideoExportPacket(data: sound.data, presentationTime: sound.time, decodeTime: sound.time, duration: duration, isKeyframe: true)
        guard let file else { return waitingSounds.append(packet) }
        if !file.write(packet, to: .audio) { _ = fail() }
    }

    private func endSound(at end: Int64) {
        guard isGoing, let sounds, heardRate > 0 else { return }
        if let packets = sounds.finish() { keep(packets, priming: sounds.primingFrames) } else { _ = fail() }
        let heard = Int64((Double(soundFrames) * Double(soundRate) / heardRate).rounded())
        for packet in soundTail { write(packet, until: min(heard, end)) }
        (soundTail, heardRate) = ([], 0)
    }

    private func close(at end: Int64, soundEnd: Int64) -> Bool {
        endSound(at: soundEnd)
        if isGoing, file == nil { open() }
        if isGoing, let lastPicture { write(lastPicture, duration: max(1, end - lastPicture.presentationTime)) }
        let isWritten = isGoing && lastPicture != nil && file?.finish() == true && destination.map { file?.move(to: $0) == true } ?? true
        let succeeded: Bool = lock.withLock {
            if state == .finishing { state = isWritten ? .written : .failed }
            return state == .written
        }
        if !succeeded { discard() }
        file = nil
        return succeeded
    }
}
