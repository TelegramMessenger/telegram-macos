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
    private static let frameRate = 30.0
    private static let keyFrameInterval = 60
    private static let videoBitRates = 100_000 ... 50_000_000
    private static let bitsPerPixel = 3
    private static let soundRates = [32_000, 44_100, 48_000]
    private static let soundPacket: Int64 = 1024
    private static let heldSounds = 3
    private static let maximumSounds = 64
    private static let maximumFrames = 64
    private static let firstStall = 0.05
    private static let stall = 2.0
    private static let baselineProfile: UInt8 = 66
    private static let reorderedFrames = 2
    private static let headerFrameRate = 60.0

    private let url: URL
    private let format: PlatformMovieFormat
    private let size: (width: Int, height: Int)
    private let turn: AffineTransform
    private let sample: (PlatformVideoFrame, PlatformVideoTime) -> AnyObject
    private let pictures: PlatformH264Encoder
    private let sounds: PlatformAACEncoder?
    private let soundRate: Int
    private let soundBitRate: Int
    private let queue = DispatchQueue(label: "PlatformServices.movie-writer", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSLock()
    private var state = State.open
    private var pendingFrames = 0
    private var encodedFrames = 0
    private var frameLimit = 4
    private var lastTime: Int64?
    private var stalled: (count: Int, since: Double)?
    private var pendingSounds = 0
    private var pictureTime: Int64 = 0

    private var file: VideoExportFile?
    private var ownsFile = false
    private var configuration: Data?
    private var timeline = VideoExportTimeline(timescale: PortableMovieWriter.timescale, frameRate: PortableMovieWriter.frameRate)
    private var waitingPictures: [PlatformH264Frame] = []
    private var waitingSounds: [VideoExportPacket] = []
    private var lastPicture: PlatformH264Frame?
    private var soundFrames: Int64 = 0
    private var soundPackets: Int64 = 0
    private var soundTail: [(data: Data, time: Int64)] = []

    public init?(_ url: URL, _ format: PlatformMovieFormat, _ encoders: PlatformMovieEncoders) {
        let isAcross = format.look.turn == .quarter || format.look.turn == .threeQuarters
        let size = isAcross ? (width: format.height, height: format.width) : (width: format.width, height: format.height)
        guard url.isFileURL, PlatformVideoFrame.bytes(width: size.width, height: size.height) > 0, size.width.isMultiple(of: 2), size.height.isMultiple(of: 2),
              (1 ... 2).contains(format.soundChannels), format.soundRate.map({ (8_000 ... 192_000).contains($0) }) ?? true else { return nil }
        let usual = size.width * size.height * Self.bitsPerPixel
        let asked = format.videoKilobits.map { $0.multipliedReportingOverflow(by: 1000) }.map { $0.overflow ? Int.max : $0.partialValue } ?? usual
        let bitRate = min(max(asked, Self.videoBitRates.lowerBound), Self.videoBitRates.upperBound)
        soundRate = format.soundRate.flatMap { Self.soundRates.contains($0) ? $0 : nil } ?? 48_000
        soundBitRate = min(max(format.audioKilobits ?? 96 * format.soundChannels, 32), 320) * 1000
        guard let pictures = encoders.picture(PlatformH264EncoderConfiguration(
            width: size.width, height: size.height, frameRate: Self.frameRate, keyFrameInterval: Self.keyFrameInterval, bitRate: bitRate, timescale: Self.timescale
        )) else { return nil }
        if format.soundRate != nil {
            guard let sounds = encoders.sound(PlatformAACEncoderConfiguration(outputSampleRate: soundRate, outputChannels: format.soundChannels, bitRate: soundBitRate)) else {
                pictures.invalidate()
                return nil
            }
            self.sounds = sounds
        } else {
            sounds = nil
        }
        (self.url, self.format, self.size, self.pictures, sample) = (url, format, size, pictures, encoders.sample)
        switch format.look.turn {
        case .none: turn = AffineTransform()
        case .quarter: turn = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 0, tY: 0)
        case .half: turn = AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: 0, tY: 0)
        case .threeQuarters: turn = AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: 0)
        }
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
            pendingFrames += 1
            (pictureTime, lastTime) = (soundTime, ticks)
            return nil
        }
        if let answer { return answer }
        guard let upright = upright(frame), let buffer = pictures.prepareBuffer(from: sample(upright, time)),
              pictures.encode(buffer, completion: { [weak self] in self?.take($0) }) else { return fail() }
        return .written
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
            guard isGoing else { return }
            let samples = stride(from: 0, to: sound.count, by: 2).map { Float(Int16(bitPattern: UInt16(sound[$0]) | UInt16(sound[$0 + 1]) << 8)) / 32768 }
            guard let time = PlatformVideoTime(ticks: soundFrames, timescale: Int32(rate)),
                  let buffer = sounds.prepareBuffer(from: PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: time)),
                  let packets = sounds.encode(buffer) else { return _ = fail() }
            soundFrames += Int64(samples.count / channels)
            keep(packets, priming: sounds.primingFrames)
            let shown = lock.withLock { pictureTime }
            let ready = soundTail.prefix(max(0, soundTail.count - Self.heldSounds)).prefix { $0.time + Self.soundPacket <= shown }.count
            for packet in soundTail.prefix(ready) { write(packet, until: .max) }
            soundTail.removeFirst(ready)
        }
        return .written
    }

    public func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
        let starts: Bool = lock.withLock {
            guard state == .open else { return false }
            state = .finishing
            return true
        }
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
        file = nil
        if ownsFile { try? FileManager.default.removeItem(at: url) }
        ownsFile = false
    }

    private func hasRoom() -> Bool {
        guard pendingFrames >= frameLimit else {
            stalled = nil
            return true
        }
        guard let stalled, stalled.count == encodedFrames else {
            stalled = (encodedFrames, PlatformClock.now)
            return false
        }
        guard frameLimit < Self.maximumFrames, PlatformClock.now - stalled.since >= (encodedFrames == 0 ? Self.firstStall : Self.stall) else { return false }
        frameLimit += 1
        self.stalled = nil
        return true
    }

    private func upright(_ frame: PlatformVideoFrame) -> PlatformVideoFrame? {
        guard frame.look.turn != .none, let turned = frame.turned(by: turn) else { return frame.look.turn == .none ? frame : nil }
        return PlatformVideoFrame(width: turned.width, height: turned.height, look: .init(matrix: frame.look.matrix, isFullRange: frame.look.isFullRange), planes: turned.planes)
    }

    private func take(_ output: PlatformH264Output) {
        lock.withLock {
            pendingFrames -= 1
            encodedFrames += 1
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
        let reserved = VideoExportTimeline.reservedHeaderSize(duration: seconds, frameRate: Self.headerFrameRate, audioSampleRate: soundRate)
        guard let configuration, let video = VideoExportTrackFormat.h264(width: size.width, height: size.height, timescale: Int(Self.timescale), configuration: configuration),
              let file = VideoExportFile(path: url.path, reservedHeaderSize: reserved, video: video, audio: audio, allowsHeaderAtEnd: true) else { return _ = fail() }
        (self.file, ownsFile) = (file, true)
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

    private func close(at end: Int64, soundEnd: Int64) -> Bool {
        if isGoing, let sounds, let rate = format.soundRate {
            if let packets = sounds.finish() { keep(packets, priming: sounds.primingFrames) } else { _ = fail() }
            let heard = Int64((Double(soundFrames) * Double(soundRate) / Double(rate)).rounded())
            for packet in soundTail { write(packet, until: min(heard, soundEnd)) }
            soundTail = []
        }
        if isGoing, file == nil { open() }
        if isGoing, let lastPicture { write(lastPicture, duration: max(1, end - lastPicture.presentationTime)) }
        let isWritten = isGoing && lastPicture != nil && file?.finish() == true
        let succeeded: Bool = lock.withLock {
            if state == .finishing { state = isWritten ? .written : .failed }
            return state == .written
        }
        file = nil
        if !succeeded { discard() }
        return succeeded
    }
}
