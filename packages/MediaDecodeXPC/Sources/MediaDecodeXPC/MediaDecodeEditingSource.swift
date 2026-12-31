#if !canImport(MacVideoPixels) || LOOM_PORTABLE
import Foundation
import PlatformServices

public final class MediaDecodeEditingSource: PlatformMediaDecoding {
    private static let maximumContents = 32
    static let timescale: Int32 = 705_600_000
    private let client: MediaDecodeClient
    private let lock = NSLock()
    private var known: [(key: String, contents: PlatformMediaContents)] = []
    private let edit: (source: MediaDecodeEditingSource, editPixels: Int32, isCancelled: () -> Bool)?

    public init(client: MediaDecodeClient = .shared) { (self.client, edit) = (client, nil) }

    private init(_ source: MediaDecodeEditingSource, _ editPixels: Int32, _ isCancelled: @escaping () -> Bool) { (client, edit) = (source.client, (source, editPixels, isCancelled)) }

    public func exporting(to size: CGSize, isCancelled: @escaping () -> Bool) -> PlatformMediaDecoding {
        MediaDecodeEditingSource(edit?.source ?? self, Int32(min(max(1, size.width * size.height), 1e9)), isCancelled)
    }

    public func contents(of url: URL) -> PlatformMediaContents? {
        let cache = edit?.source ?? self
        guard url.isFileURL, let file = try? MediaDecodeFile(path: url.path) else { return nil }
        if let contents = cache.lock.withLock({ cache.known.first { $0.key == file.key }?.contents }) { return contents }
        guard let (contents, isFinal) = read(url.path, file) else { return nil }
        guard isFinal else { return contents }
        cache.lock.withLock {
            cache.known.removeAll { $0.key == file.key }
            cache.known.append((file.key, contents))
            if cache.known.count > Self.maximumContents { cache.known.removeFirst() }
        }
        return contents
    }

    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { open(url, audio: false).map { MediaDecodePictureReader($0, edit?.isCancelled) } }

    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? {
        index == 0 ? open(url, audio: true).map { MediaDecodeSoundReader($0, edit?.isCancelled) } : nil
    }

    private func read(_ path: String, _ file: MediaDecodeFile) -> (contents: PlatformMediaContents, isFinal: Bool)? {
        let deadline = MediaDecodeWait.deadline(unless: edit?.isCancelled)
        guard let timing: MediaDecodeTiming = try? opening(until: deadline, { self.client.timing(path: path, cancellation: $0, completion: $1) }).get() else { return nil }
        let facts = opening(until: deadline) { self.client.metadata(path: path, cancellation: $0, completion: $1) }, metadata = try? facts.get()
        func length(_ track: MediaDecodeTiming.Track, _ info: MediaDecodeInfo) -> Double {
            track.duration > 0 ? track.duration + min(0, track.start) : info.durationSeconds - max(0, track.start)
        }
        func time(_ seconds: Double) -> PlatformVideoTime? {
            Int64(exactly: (max(0, seconds) * Double(Self.timescale)).rounded()).flatMap { PlatformVideoTime(ticks: $0, timescale: Self.timescale) }
        }
        var picture: PlatformMediaContents.Picture?, sound: PlatformMediaContents.Sound?
        var declared = [timing.audio].compactMap { $0 }, isFinal = Self.isFinal(facts)
        if let track = timing.video {
            guard let info = try? open(file, audio: false, editPixels: .max, until: deadline).get().info, let start = time(track.start), let duration = time(length(track, info)) else { return nil }
            if !info.sounds.isEmpty { declared = info.sounds }
            let size = CGSize(width: CGFloat((Double(info.width) * info.sampleAspectRatio).rounded()), height: CGFloat(info.height))
            picture = PlatformMediaContents.Picture(start: start, duration: duration, size: size, transform: info.turn, frameRate: info.frameRate, exportBytes: info.exportBytes)
        }
        if !declared.isEmpty {
            let opened = open(file, audio: true, editPixels: 1, until: deadline)
            if let info = try? opened.get().info, let track = info.sounds.first, let start = time(track.start), let duration = time(length(track, info)) {
                sound = PlatformMediaContents.Sound(start: start, duration: duration, sampleRate: info.sampleRate, channels: info.channels)
            }
            isFinal = isFinal && Self.isFinal(opened)
        }
        let end = [picture.map { $0.start.seconds + $0.duration.seconds }, sound.map { $0.start.seconds + $0.duration.seconds }].compactMap { $0 }.max() ?? 0
        guard picture != nil || sound != nil, let duration = time(max(end, metadata?.duration ?? 0)), edit?.isCancelled() != true else { return nil }
        let unreadable = sound != nil ? [] : declared.map { track in
            PlatformMediaRange(start: max(0, track.start), end: track.duration > 0 ? track.start + track.duration : duration.seconds)
        }
        return (PlatformMediaContents(duration: duration, picture: picture, sounds: sound.map { [$0] } ?? [], title: metadata?.title, unreadableSounds: unreadable), isFinal)
    }

    private static func isFinal<Value>(_ result: Result<Value, MediaDecodeError>) -> Bool {
        if case let .failure(error) = result { [.rejected, .missingTrack, .poisoned].contains(error) } else { true }
    }

    private func open(_ url: URL, audio: Bool) -> MediaDecodeStream? {
        url.isFileURL ? (try? MediaDecodeFile(path: url.path)).flatMap { try? open($0, audio: audio, editPixels: audio ? 1 : edit?.editPixels ?? 0).get() } : nil
    }

    private func open(_ file: MediaDecodeFile, audio: Bool, editPixels: Int32, until deadline: DispatchTime? = nil) -> Result<MediaDecodeStream, MediaDecodeError> {
        let input = MediaDecodeChunkInput(file), result = opening(until: deadline) {
            self.client.open(input: input, size: file.size, identity: file.key, audio: audio, hardware: false, editPixels: editPixels, prefetchVideo: true, cancellation: $0, completion: $1)
        }
        if case .failure(.rejected) = result, input.hasFailed { return .failure(.interrupted) }
        return result
    }

    private func opening<T>(until deadline: DispatchTime?, _ start: (MediaDecodeOpenCancellation, @escaping (Result<T, MediaDecodeError>) -> Void) -> Void) -> Result<T, MediaDecodeError> {
        let cancellation = MediaDecodeOpenCancellation()
        let result = MediaDecodeWait.result(until: deadline, unless: edit?.isCancelled) { start(cancellation, $0) }
        if case .failure = result { cancellation.cancel() }
        return result
    }
}

private final class MediaDecodePictureReader: PlatformMediaPictureReader {
    private let cursor: MediaDecodeCursor

    init(_ stream: MediaDecodeStream, _ isCancelled: (() -> Bool)?) { cursor = MediaDecodeCursor(stream, isCancelled) }

    func seek(to time: PlatformVideoTime) -> Bool { cursor.seek(to: time) }

    func read() -> PlatformMediaRead<PlatformMediaPicture> {
        switch cursor.read() {
        case let .next(shot):
            guard let pixels = shot.frame.pixels.native, let picture = PlatformVideoFrame(pixels) else { return .failed }
            return .next(PlatformMediaPicture(frame: picture, time: shot.time))
        case .ended: return .ended
        case .failed: return .failed
        }
    }
}

final class MediaDecodeCursor {
    struct Shot {
        let frame: MediaDecodeVideoFrame
        let time: PlatformVideoTime
    }

    private static let steps: [Double] = [0, 1, 10, .infinity]
    private static let tolerance = 1e-6
    private let stream: MediaDecodeStream
    private let isCancelled: (() -> Bool)?
    private var ready: [Shot] = []

    var info: MediaDecodeInfo { stream.info }

    init(_ stream: MediaDecodeStream, _ isCancelled: (() -> Bool)? = nil) { (self.stream, self.isCancelled) = (stream, isCancelled) }

    deinit { stream.close() }

    func seek(to time: PlatformVideoTime) -> Bool {
        ready = []
        let target = time.seconds + Self.tolerance, deadline = MediaDecodeWait.deadline(unless: isCancelled)
        for step in Self.steps {
            let start = max(0, time.seconds - step)
            let position = step == 0 ? MediaTime(value: time.ticks, timescale: time.timescale) : MediaTime(seconds: start, preferredTimescale: MediaDecodeEditingSource.timescale)
            guard MediaDecodeWait.wait(until: deadline, unless: isCancelled, { self.stream.seek(to: position, completion: $0) }) == true else { return false }
            var shown: Shot?
            search: while true {
                switch next(until: deadline) {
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

    func read() -> PlatformMediaRead<Shot> { ready.isEmpty ? next(until: MediaDecodeWait.deadline(unless: isCancelled)) : .next(ready.removeFirst()) }

    private func next(until deadline: DispatchTime) -> PlatformMediaRead<Shot> {
        while true {
            switch MediaDecodeWait.result(until: deadline, unless: isCancelled, stream.read) {
            case let .success(.video(frame)?):
                guard frame.pts.isNumeric else { return .failed }
                if let time = PlatformVideoTime(ticks: frame.pts.value, timescale: frame.pts.timescale) { return .next(Shot(frame: frame, time: time)) }
            case .success(nil): return .ended
            case .success(.audio?), .failure: return .failed
            }
        }
    }
}

private extension PlatformVideoFrame {
    init?(_ pixels: MediaPlaneBuffer) {
        guard pixels.format != .bgra else { return nil }
        if pixels.color.primaries == 3 {
            self.init(width: pixels.width, height: pixels.height, pixels: pixels.bgra(processors: ProcessInfo.processInfo.activeProcessorCount), blueFirst: true)
            return
        }
        let look = Look(matrix: pixels.color.matrix == 2 || pixels.color.matrix == 3 ? .bt709 : .bt601, isFullRange: pixels.format == .fullRange)
        self.init(width: pixels.width, height: pixels.height, look: look, nv12: pixels.bytes, stride: nil)
    }
}

private final class MediaDecodeSoundReader: PlatformMediaSoundReader {
    private static let settling = 0.1
    private let stream: MediaDecodeStream
    private let isCancelled: (() -> Bool)?
    private var clock: MediaDecodeSoundClock
    private var ready: (label: Int, frame: MediaDecodeAudioFrame)?

    init(_ stream: MediaDecodeStream, _ isCancelled: (() -> Bool)?) { (self.stream, self.isCancelled, clock) = (stream, isCancelled, MediaDecodeSoundClock(rate: stream.info.sampleRate)) }

    deinit { stream.close() }

    func seek(to time: PlatformVideoTime) -> Bool {
        (ready, clock) = (nil, MediaDecodeSoundClock(rate: stream.info.sampleRate))
        let start = MediaTime(seconds: max(0, time.seconds - Self.settling), preferredTimescale: MediaDecodeEditingSource.timescale)
        return MediaDecodeWait.wait(until: MediaDecodeWait.deadline(unless: isCancelled), unless: isCancelled) { self.stream.seek(to: start, completion: $0) } == true
    }

    func read() -> PlatformMediaRead<PlatformMediaSound> {
        let deadline = MediaDecodeWait.deadline(unless: isCancelled)
        while true {
            let part: (label: Int, frame: MediaDecodeAudioFrame)
            if let ready {
                (part, self.ready) = (ready, nil)
            } else {
                switch next(until: deadline) {
                case .ended: return .ended
                case .failed: return .failed
                case let .next(value): part = value
                }
            }
            let frame = part.frame
            if !clock.isRunning {
                switch next(until: deadline) {
                case .failed: return .failed
                case .ended: break
                case let .next(following): ready = following
                }
            }
            let start = clock.place(part.label, count: frame.sampleCount, following: ready?.label), skipped = max(0, -start)
            guard skipped < frame.sampleCount else { continue }
            guard let time = PlatformVideoTime(ticks: Int64(start + skipped), timescale: Int32(frame.sampleRate)) else { return .failed }
            let bytes = [UInt8](frame.data)
            let samples = stride(from: skipped * frame.channels * 2, to: bytes.count, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768 }
            return .next(PlatformMediaSound(samples: samples, time: time))
        }
    }

    private func next(until deadline: DispatchTime) -> PlatformMediaRead<(label: Int, frame: MediaDecodeAudioFrame)> {
        switch MediaDecodeWait.result(until: deadline, unless: isCancelled, stream.read) {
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
