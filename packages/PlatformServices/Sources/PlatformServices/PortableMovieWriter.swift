import Foundation

public struct PlatformMovieEncoders {
    public let picture: (PlatformH264EncoderConfiguration) -> PlatformH264Encoder?
    public let sound: (PlatformAACEncoderConfiguration) -> PlatformAACEncoder?
    public let sample: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject
    let forExport: ((_ isCancelled: @escaping () -> Bool) -> PlatformMovieEncoders)?

    public init(picture: @escaping (PlatformH264EncoderConfiguration) -> PlatformH264Encoder?, sound: @escaping (PlatformAACEncoderConfiguration) -> PlatformAACEncoder?,
                forExport: ((_ isCancelled: @escaping () -> Bool) -> PlatformMovieEncoders)? = nil,
                sample: @escaping (PlatformVideoFrame, PlatformVideoTime) -> AnyObject) {
        (self.picture, self.sound, self.sample) = (picture, sound, sample)
        self.forExport = forExport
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
    private static let maximumWrites = 64
    private static let firstStall = 0.05
    private static let stall = 2.0
    private static let baselineProfile: UInt8 = 66
    private static let reorderedFrames = 2
    private let growth: ((Int64, Int64) -> Void)?

    private let url: URL
    private let format: PlatformMovieFormat
    private let size: (width: Int, height: Int)
    private let sample: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject
    private let pictures: PlatformH264Encoder
    private var soundEncoder: PlatformAACEncoder?
    private var sounds: PlatformAACEncoder? { lock.withLock { soundEncoder } }
    private let soundRate: Int
    private let soundBitRate: Int
    private let queue = DispatchQueue(label: "PlatformServices.movie-writer", qos: .userInitiated)
    private let lock = NSCondition()
    private let opening = DispatchGroup()
    private var state = State.open
    private var completion: ((Bool) -> Void)?
    private var tracks: VideoExportInterleaving
    private var lastTime: Int64?
    private var stalled: (count: Int, since: Double)?
    private var pendingWrites = 0
    private var pictureTime: Int64 = 0

    private var file: VideoExportFile?
    private var saved: PlatformMovieFile?
    public var result: PlatformMovieFile? { lock.withLock { saved } }
    private var configuration: Data?
    private var timeline: VideoExportTimeline
    private var waitingPictures: [PlatformH264Frame] = []
    private var waitingSounds: [VideoExportPacket] = []
    private var lastPicture: PlatformH264Frame?
    private var soundFrames: Int64 = 0
    private var inputRate = 0.0
    private var soundPackets: Int64 = 0
    private var soundTail: [(data: Data, time: Int64)] = []

    public init?(_ url: URL, _ format: PlatformMovieFormat, _ encoders: PlatformMovieEncoders, frameRate: Double = 30, growth: ((Int64, Int64) -> Void)? = nil) {
        let isAcross = format.look.turn == .quarter || format.look.turn == .threeQuarters
        guard url.isFileURL, PlatformVideoFrame.bytes(width: format.width, height: format.height) > 0,
              (1 ... 2).contains(format.soundChannels), format.soundRate.map({ (8_000 ... 192_000).contains($0) }) ?? true else { return nil }
        let input = isAcross ? (format.height, format.width) : (format.width, format.height)
        let size = growth == nil ? PlatformH264EncoderConfiguration.size(nearest: input.0, input.1) : (width: format.width, height: format.height)
        let rate = frameRate.isFinite && frameRate > 0 ? min(frameRate, 240) : 30
        timeline = VideoExportTimeline(timescale: Self.timescale, frameRate: rate)
        tracks = VideoExportInterleaving(frameLimit: growth == nil ? 4 : 8)
        tracks.hasAudio = format.soundRate != nil
        self.growth = growth
        let usual = size.width * size.height * Self.bitsPerPixel
        let asked = format.videoKilobits.map { $0.multipliedReportingOverflow(by: 1000) }.map { $0.overflow ? Int.max : $0.partialValue } ?? usual
        let bitRate = min(max(asked, Self.videoBitRates.lowerBound), Self.videoBitRates.upperBound)
        soundRate = format.soundRate.flatMap { Self.soundRates.contains($0) ? $0 : nil } ?? 48_000
        soundBitRate = min(max(format.audioKilobits ?? 96 * format.soundChannels, 32), 320) * 1000
        guard let pictures = encoders.picture(PlatformH264EncoderConfiguration(
            width: size.width, height: size.height, frameRate: rate, keyFrameInterval: format.keyFrameInterval, bitRate: bitRate, timescale: Self.timescale
        )) else { return nil }
        if format.soundRate != nil {
            guard let sounds = encoders.sound(PlatformAACEncoderConfiguration(outputSampleRate: soundRate, outputChannels: format.soundChannels, bitRate: soundBitRate)) else {
                pictures.invalidate()
                return nil
            }
            soundEncoder = sounds
        }
        (self.url, self.format, self.size, self.pictures, sample) = (url, format, size, pictures, encoders.sample)
    }

    deinit { cancel() }

    public func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer {
        guard format.fits(frame), let ticks = time.ticks(in: Self.timescale), let soundTime = time.ticks(in: Int32(soundRate)) else { return fail() }
        let answer: PlatformMovieAnswer? = lock.withLock {
            guard state == .open else { return .failed }
            if let lastTime, ticks <= lastTime { return .written }
            guard hasRoom(), canQueue else { return .skipped }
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
        guard let rate = format.soundRate, sound.count.isMultiple(of: 2 * channels) else { return fail() }
        guard !sound.isEmpty else { return .written }
        let answer: PlatformMovieAnswer = lock.withLock {
            guard state == .open else { return .failed }
            guard canQueue else { return .skipped }
            pendingWrites += 1
            return .written
        }
        guard answer == .written else { return answer }
        enqueue { [self] in
            let samples = stride(from: 0, to: sound.count, by: 2).map { Float(Int16(bitPattern: UInt16(sound[$0]) | UInt16(sound[$0 + 1]) << 8)) / 32768 }
            guard let sounds, let time = PlatformVideoTime(ticks: soundFrames, timescale: Int32(rate)),
                  let buffer = sounds.prepareBuffer(from: PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: time)) else { return _ = fail() }
            encode(buffer, with: sounds)
        }
        return .written
    }

    private func encode(_ buffer: PlatformAudioBuffer, with encoder: PlatformAACEncoder) {
        guard isGoing, buffer.sampleRate.isFinite, buffer.sampleRate > 0, let packets = encoder.encode(buffer) else { return _ = fail() }
        inputRate = buffer.sampleRate
        soundFrames += buffer.frameCount
        keep(packets, priming: encoder.primingFrames)
        let shown = lock.withLock { tracks.videoFinished ? Int64.max : pictureTime }
        let ready = soundTail.prefix(max(0, soundTail.count - Self.heldSounds)).prefix { $0.time + Self.soundPacket <= shown }.count
        for packet in soundTail.prefix(ready) { write(packet, until: .max) }
        soundTail.removeFirst(ready)
    }

    public func appendSamples(from reader: PlatformMediaSampleReader) -> Bool {
        guard reader.hasAudio == tracks.hasAudio else { return false }
        var receivedSound = false
        while let track = nextTrack() {
            let accepted = autoreleasepool { () -> Bool in
                guard let sample = reader.nextSample(track) else {
                    guard !reader.failed, track != .audio || receivedSound else { return false }
                    lock.withLock {
                        if track == .video { tracks.videoFinished = true } else { tracks.audioFinished = true }
                    }
                    return true
                }
                guard isGoing, !reader.failed else { return false }
                if track == .video {
                    guard let buffer = pictures.prepareBuffer(from: sample),
                          let time = PlatformVideoTime(seconds: buffer.presentationTime, timescale: Int32(soundRate)) else { return false }
                    lock.withLock {
                        tracks.submitFrame(at: buffer.presentationTime)
                        pictureTime = time.ticks
                    }
                    return pictures.encode(buffer) { [weak self] in self?.take($0) }
                }
                guard let sounds, let buffer = sounds.prepareBuffer(from: sample), buffer.frameCount > 0, buffer.endTime.isFinite else { return false }
                receivedSound = true
                lock.withLock {
                    tracks.lastAudioTime = buffer.endTime
                    pendingWrites += 1
                }
                enqueue { [weak sounds] in if let sounds { self.encode(buffer, with: sounds) } }
                return true
            }
            if !accepted { return false }
        }
        return isGoing && !reader.failed
    }

    private func nextTrack() -> PlatformMediaTrack? {
        let deadline = PlatformClock.now + MediaMovieExport.patience
        lock.lock()
        defer { lock.unlock() }
        while state == .open {
            if canQueue {
                if !tracks.videoFinished && tracks.acceptsVideo { return .video }
                if tracks.hasAudio && !tracks.audioFinished && tracks.acceptsAudio { return .audio }
            }
            if tracks.videoFinished && (!tracks.hasAudio || tracks.audioFinished) { break }
            guard PlatformClock.now < deadline else { state = .failed; break }
            let count = tracks.encodedFrames
            if !lock.wait(until: Date(timeIntervalSinceNow: 0.02)) { tracks.raiseLimit(ifStalledSince: count) }
        }
        return nil
    }

    public func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
        finish(at: end, timeout: MediaMovieExport.finishTimeout, completed: completed)
    }

    func finish(at end: PlatformVideoTime, timeout: TimeInterval, completed: @escaping (Bool) -> Void) {
        lock.lock()
        if completion != nil {
            lock.unlock()
            return completed(false)
        }
        guard state == .open, let ticks = end.ticks(in: Self.timescale), let soundEnd = end.ticks(in: Int32(soundRate)) else {
            lock.unlock()
            cancel()
            return completed(false)
        }
        state = .finishing
        completion = completed
        lock.unlock()
        let worker = DispatchQueue.global(qos: .userInitiated)
        worker.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.cancel() }
        worker.async { [self] in
            pictures.finish()
            queue.async { self.close(at: ticks, soundEnd: soundEnd) }
        }
    }

    public func cancel() {
        lock.lock()
        guard state != .written, state != .cancelled else {
            lock.unlock()
            return
        }
        state = .cancelled
        let callback = completion, output = file, audio = soundEncoder
        completion = nil
        soundEncoder = nil
        lock.broadcast()
        lock.unlock()
        withExtendedLifetime(audio) {}
        _ = opening.wait(timeout: .now() + 0.25)
        output?.discard()
        pictures.invalidate()
        callback?(false)
    }

    private var isGoing: Bool { lock.withLock { state == .open || state == .finishing } }

    private func fail() -> PlatformMovieAnswer {
        lock.withLock { if state == .open || state == .finishing { state = .failed; lock.broadcast() } }
        return .failed
    }

    private var canQueue: Bool { pendingWrites + tracks.pendingFrames < Self.maximumWrites }
    private func hasRoom() -> Bool {
        guard tracks.isEncoderFull else {
            stalled = nil
            return true
        }
        let encodedFrames = tracks.encodedFrames
        guard let stalled, stalled.count == encodedFrames else {
            stalled = (encodedFrames, PlatformClock.now)
            return false
        }
        guard PlatformClock.now - stalled.since >= (encodedFrames == 0 ? Self.firstStall : Self.stall) else { return false }
        tracks.raiseLimit(ifStalledSince: encodedFrames)
        self.stalled = nil
        return !tracks.isEncoderFull
    }

    private func take(_ output: PlatformH264Output) {
        switch output {
        case .dropped: break
        case .failed: _ = fail()
        case let .frame(frame):
            lock.withLock { pendingWrites += 1 }
            enqueue { self.add(frame) }
        }
        lock.withLock { tracks.finishFrame(); lock.signal() }
    }

    private func enqueue(_ write: @escaping () -> Void) {
        queue.async { [self] in
            if isGoing { autoreleasepool(invoking: write) }
            lock.withLock { pendingWrites -= 1; lock.signal() }
        }
    }

    private func add(_ frame: PlatformH264Frame) {
        if configuration == nil { configuration = frame.decoderConfiguration }
        guard file == nil else { return write(frame) }
        waitingPictures.append(frame)
        if waitingPictures.count >= VideoExportTimeline.reorderProbeCount { open() }
    }

    private func open() {
        let isBaseline = configuration.map { $0.dropFirst().first == Self.baselineProfile } ?? false
        timeline.resolve(presentationTimes: waitingPictures.map(\.presentationTime), minimumDepth: isBaseline ? 0 : Self.reorderedFrames)
        let audio = format.soundRate.flatMap { _ in
            VideoExportTrackFormat.aac(sampleRate: soundRate, channels: format.soundChannels, bitRate: soundBitRate,
                                       configuration: Data(VideoExportTimeline.aacDecoderConfiguration(sampleRate: soundRate, channels: format.soundChannels)))
        }
        let seconds = format.expectedSeconds.map { $0.isFinite ? min(max($0, 0), 3600) : 0 } ?? 0
        let reserved = VideoExportTimeline.reservedHeaderSize(duration: seconds, frameRate: growth == nil ? 60 : 240, audioSampleRate: soundRate)
        guard format.soundRate == nil || audio != nil, let configuration,
              let video = VideoExportTrackFormat.h264(width: size.width, height: size.height, timescale: Int(Self.timescale), configuration: configuration),
              let file = createFile(reserved, video, audio), isGoing else { return _ = fail() }
        if let growth {
            let header = file.headerSize
            file.onGrowth = { [weak self] size in if self?.isGoing == true { growth(size, header) } }
            growth(header, header)
            guard isGoing else { return }
        }
        let (pictures, sounds) = (waitingPictures, waitingSounds)
        (waitingPictures, waitingSounds) = ([], [])
        pictures.forEach(write)
        for packet in sounds where !isGoing || !file.write(packet, to: .audio) { return _ = fail() }
    }

    private func createFile(_ reserved: Int64, _ video: VideoExportTrackFormat, _ audio: VideoExportTrackFormat?) -> VideoExportFile? {
        opening.enter()
        defer { opening.leave() }
        guard isGoing, let output = VideoExportFile(path: url.path, reservedHeaderSize: reserved, video: video, audio: audio, allowsHeaderAtEnd: true, exclusive: true) else { return nil }
        lock.withLock { if state == .open || state == .finishing { file = output } }
        if file == nil { output.discard() }
        return file
    }

    private func write(_ frame: PlatformH264Frame) {
        if let lastPicture { write(lastPicture, duration: lastPicture.duration ?? (growth == nil ? 0 : timeline.frameTicks)) }
        lastPicture = frame
    }

    private func write(_ frame: PlatformH264Frame, duration: Int64) {
        guard isGoing else { return }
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

    private func close(at end: Int64, soundEnd: Int64) {
        if lock.withLock({ tracks.pendingFrames != 0 }) { _ = fail() }
        if isGoing, let sounds, inputRate > 0 {
            if let packets = sounds.finish() { keep(packets, priming: sounds.primingFrames) } else { _ = fail() }
            if soundPackets * Self.soundPacket <= sounds.primingFrames { _ = fail() }
            let heard = Int64((Double(soundFrames) * Double(soundRate) / inputRate).rounded())
            for packet in soundTail { write(packet, until: min(heard, soundEnd)) }
            soundTail = []
        }
        if isGoing, file == nil { open() }
        if isGoing, let lastPicture { write(lastPicture, duration: lastPicture.duration ?? max(1, end - lastPicture.presentationTime)) }
        let isWritten = isGoing && lastPicture != nil && file?.finish() == true
        let (callback, success, output, audio) = lock.withLock {
            defer { completion = nil; file = nil; soundEncoder = nil }
            if state == .finishing {
                saved = isWritten ? file?.result : nil
                state = saved == nil ? .failed : .written
            }
            return (completion, state == .written, file, soundEncoder)
        }
        if !success { output?.discard() }
        withExtendedLifetime(audio) {}
        callback?(success)
    }
}
