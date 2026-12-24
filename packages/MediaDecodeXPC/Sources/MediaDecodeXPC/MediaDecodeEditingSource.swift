#if !canImport(MacVideoPixels)
import Foundation
import PlatformServices

public final class MediaDecodeEditingSource: PlatformMediaDecoding {
    private static let maximumContents = 32
    fileprivate static let timescale: Int32 = 705_600_000
    private let client: MediaDecodeClient
    private let lock = NSLock()
    private var known: [(key: String, contents: PlatformMediaContents)] = []

    public init(client: MediaDecodeClient = .shared) { self.client = client }

    public func contents(of url: URL) -> PlatformMediaContents? {
        guard url.isFileURL, let file = MediaDecodeFile(path: url.path) else { return nil }
        if let contents = lock.withLock({ known.first { $0.key == file.key }?.contents }) { return contents }
        guard let contents = read(url.path, file) else { return nil }
        lock.withLock {
            known.append((file.key, contents))
            if known.count > Self.maximumContents { known.removeFirst() }
        }
        return contents
    }

    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { open(url, audio: false).map(MediaDecodePictureReader.init) }

    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? {
        index == 0 ? open(url, audio: true).map(MediaDecodeSoundReader.init) : nil
    }

    private func read(_ path: String, _ file: MediaDecodeFile) -> PlatformMediaContents? {
        guard let timing = MediaDecodeAnswer.value({ self.client.timing(path: path, completion: $0) }) else { return nil }
        let metadata = MediaDecodeAnswer.value { self.client.metadata(path: path, completion: $0) }
        func length(_ track: MediaDecodeTiming.Track, _ info: MediaDecodeInfo) -> Double {
            track.duration > 0 ? track.duration + min(0, track.start) : info.durationSeconds - max(0, track.start)
        }
        func time(_ seconds: Double) -> PlatformVideoTime? { PlatformVideoTime(seconds: (max(0, seconds) * 1e9).rounded() / 1e9, timescale: Self.timescale) }
        var picture: PlatformMediaContents.Picture?, sound: PlatformMediaContents.Sound?
        if let track = timing.video {
            guard let info = open(file, audio: false)?.info, let start = time(track.start), let duration = time(length(track, info)) else { return nil }
            let size = CGSize(width: CGFloat((Double(info.width) * info.sampleAspectRatio).rounded()), height: CGFloat(info.height))
            let turn = info.displayMatrix.map { AffineTransform(m11: $0.a, m12: $0.b, m21: $0.c, m22: $0.d, tX: $0.tx, tY: $0.ty) }
            picture = PlatformMediaContents.Picture(start: start, duration: duration, size: size, transform: turn ?? AffineTransform(rotationByRadians: info.rotationRadians), frameRate: info.frameRate)
        }
        if let track = timing.audio, let info = open(file, audio: true)?.info, let start = time(track.start), let duration = time(length(track, info)) {
            sound = PlatformMediaContents.Sound(start: start, duration: duration, sampleRate: info.sampleRate, channels: info.channels)
        }
        let end = [picture.map { $0.start.seconds + $0.duration.seconds }, sound.map { $0.start.seconds + $0.duration.seconds }].compactMap { $0 }.max() ?? 0
        guard picture != nil || sound != nil, let duration = time(max(end, metadata?.duration ?? 0)) else { return nil }
        return PlatformMediaContents(duration: duration, picture: picture, sounds: sound.map { [$0] } ?? [], title: metadata?.title)
    }

    private func open(_ url: URL, audio: Bool) -> MediaDecodeStream? {
        url.isFileURL ? MediaDecodeFile(path: url.path).flatMap { open($0, audio: audio) } : nil
    }

    private func open(_ file: MediaDecodeFile, audio: Bool) -> MediaDecodeStream? {
        MediaDecodeAnswer.value {
            self.client.open(input: MediaDecodeFileInput(file), size: file.size, identity: file.key, audio: audio, hardware: false, prefetchVideo: true, completion: $0)
        }
    }
}

private enum MediaDecodeAnswer {
    private static let patience: TimeInterval = 60
    private static let pause: TimeInterval = 0.01

    static func wait<Value>(_ start: (@escaping (Value) -> Void) -> Void) -> Value? {
        let answered = DispatchSemaphore(value: 0), lock = NSLock()
        var result: Value?
        start { value in
            lock.withLock { result = value }
            answered.signal()
        }
        return answered.wait(timeout: .now() + patience) == .success ? lock.withLock { result } : nil
    }

    static func result<Value>(_ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Result<Value, MediaDecodeError> {
        let deadline = ProcessInfo.processInfo.systemUptime + patience
        while true {
            let result = wait(start) ?? .failure(.unavailable)
            guard case .failure(.busy) = result, ProcessInfo.processInfo.systemUptime < deadline else { return result }
            Thread.sleep(forTimeInterval: pause)
        }
    }

    static func value<Value>(_ start: (@escaping (Result<Value, MediaDecodeError>) -> Void) -> Void) -> Value? { try? result(start).get() }
}

private final class MediaDecodeFileInput: MediaDecodeInputSource {
    private let file: MediaDecodeFile
    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.editing-input", qos: .userInitiated)

    init(_ file: MediaDecodeFile) { self.file = file }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async { [file] in
            guard offset >= 0, offset <= file.size, count > 0, count <= MediaDecodeNeed.maximumBytes else { return reply(nil) }
            let length = Int(min(Int64(count), file.size - offset))
            guard length > 0 else { return reply(Data()) }
            var bytes = [UInt8](repeating: 0, count: length)
            let read = Platform.current.regularFiles.readChunk(file.handle.fileDescriptor, at: offset, count: length, into: &bytes)
            reply(read.flatMap { (0 ... length).contains($0) ? Data(bytes.prefix($0)) : nil })
        }
    }
}

private final class MediaDecodePictureReader: PlatformMediaPictureReader {
    private static let steps: [Double] = [0, 1, 10, .infinity]
    private static let tolerance = 1e-6
    private let stream: MediaDecodeStream
    private var ready: [PlatformMediaPicture] = []

    init(_ stream: MediaDecodeStream) { self.stream = stream }

    deinit { stream.close() }

    func seek(to time: PlatformVideoTime) -> Bool {
        ready = []
        let target = time.seconds + Self.tolerance
        for step in Self.steps {
            let start = max(0, time.seconds - step)
            let position = step == 0 ? MediaTime(value: time.ticks, timescale: time.timescale) : MediaTime(seconds: start, preferredTimescale: MediaDecodeEditingSource.timescale)
            guard MediaDecodeAnswer.wait({ self.stream.seek(to: position, completion: $0) }) == true else { return false }
            var shown: PlatformMediaPicture?
            search: while true {
                switch next() {
                case .failed: return false
                case .ended: break search
                case let .next(picture) where picture.time.seconds > target:
                    ready = [picture]
                    break search
                case let .next(picture):
                    shown = picture
                    if step == 0 { break search }
                }
            }
            if let shown {
                ready.insert(shown, at: 0)
                return true
            }
            if start == 0 { return true }
            ready = []
        }
        return true
    }

    func read() -> PlatformMediaRead<PlatformMediaPicture> { ready.isEmpty ? next() : .next(ready.removeFirst()) }

    private func next() -> PlatformMediaRead<PlatformMediaPicture> {
        while true {
            switch MediaDecodeAnswer.result({ self.stream.read(completion: $0) }) {
            case let .success(.video(frame)?):
                guard frame.pts.isNumeric, let pixels = frame.pixels.native, let picture = PlatformVideoFrame(pixels) else { return .failed }
                if let time = PlatformVideoTime(ticks: frame.pts.value, timescale: frame.pts.timescale) { return .next(PlatformMediaPicture(frame: picture, time: time)) }
            case .success(nil): return .ended
            case .success(.audio?), .failure: return .failed
            }
        }
    }
}

private extension PlatformVideoFrame {
    init?(_ pixels: MediaPlaneBuffer) {
        guard pixels.format != .bgra else { return nil }
        let look = Look(matrix: pixels.color.matrix == 2 || pixels.color.matrix == 3 ? .bt709 : .bt601, isFullRange: pixels.format == .fullRange)
        let luma = pixels.width * pixels.height, chroma = (pixels.width + 1) / 2 * ((pixels.height + 1) / 2)
        var planes = Array(pixels.bytes.prefix(luma))
        planes.reserveCapacity(luma + chroma * 2)
        for component in 0 ... 1 { planes += (0 ..< chroma).map { pixels.bytes[luma + $0 * 2 + component] } }
        self.init(width: pixels.width, height: pixels.height, look: look, planes: planes)
    }
}

private final class MediaDecodeSoundReader: PlatformMediaSoundReader {
    private static let settling = 0.1
    private let stream: MediaDecodeStream
    private var clock: MediaDecodeSoundClock
    private var ready: (label: Int, frame: MediaDecodeAudioFrame)?

    init(_ stream: MediaDecodeStream) { (self.stream, clock) = (stream, MediaDecodeSoundClock(rate: stream.info.sampleRate)) }

    deinit { stream.close() }

    func seek(to time: PlatformVideoTime) -> Bool {
        (ready, clock) = (nil, MediaDecodeSoundClock(rate: stream.info.sampleRate))
        let start = MediaTime(seconds: max(0, time.seconds - Self.settling), preferredTimescale: MediaDecodeEditingSource.timescale)
        return MediaDecodeAnswer.wait { self.stream.seek(to: start, completion: $0) } == true
    }

    func read() -> PlatformMediaRead<PlatformMediaSound> {
        while true {
            let part: (label: Int, frame: MediaDecodeAudioFrame)
            if let ready {
                (part, self.ready) = (ready, nil)
            } else {
                switch next() {
                case .ended: return .ended
                case .failed: return .failed
                case let .next(value): part = value
                }
            }
            let frame = part.frame
            if !clock.isRunning, case let .next(following) = next() { ready = following }
            let start = clock.place(part.label, count: frame.sampleCount, following: ready?.label), skipped = max(0, -start)
            guard skipped < frame.sampleCount else { continue }
            guard let time = PlatformVideoTime(ticks: Int64(start + skipped), timescale: Int32(frame.sampleRate)) else { return .failed }
            let bytes = [UInt8](frame.data)
            let samples = stride(from: skipped * frame.channels * 2, to: bytes.count, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768 }
            return .next(PlatformMediaSound(samples: samples, time: time))
        }
    }

    private func next() -> PlatformMediaRead<(label: Int, frame: MediaDecodeAudioFrame)> {
        switch MediaDecodeAnswer.result({ self.stream.read(completion: $0) }) {
        case let .success(.audio(frame)?):
            guard frame.pts.isNumeric, frame.channels == stream.info.channels, frame.sampleRate == stream.info.sampleRate,
                  frame.data.count == frame.sampleCount * frame.channels * 2 else { return .failed }
            return .next((Int((frame.pts.seconds * Double(frame.sampleRate)).rounded()), frame))
        case .success(nil): return .ended
        case .success(.video?), .failure: return .failed
        }
    }
}
#endif
