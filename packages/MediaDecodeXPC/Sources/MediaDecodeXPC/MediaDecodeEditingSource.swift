#if !canImport(MacVideoPixels) || LOOM_PORTABLE
import Foundation
import PlatformServices

public final class MediaDecodeEditingSource: PlatformMediaDecoding {
    private static let maximumContents = 32
    static let timescale: Int32 = 705_600_000
    private let client: MediaDecodeClient
    private let lock = NSLock()
    private var known: [(key: String, contents: PlatformMediaContents)] = []
    private let source: MediaDecodeEditingSource?, export: (pixels: Int32, isCancelled: () -> Bool)?

    public init(client: MediaDecodeClient = .shared) { (self.client, source, export) = (client, nil, nil) }

    private init(_ source: MediaDecodeEditingSource, _ export: (Int32, () -> Bool)? = nil) { (client, self.source, self.export) = (source.client, source, export) }

    public var playing: PlatformMediaDecoding { MediaDecodeEditingSource(source ?? self) }

    public func exporting(to size: CGSize, isCancelled: @escaping () -> Bool) -> PlatformMediaDecoding {
        MediaDecodeEditingSource(source ?? self, (Int32(min(max(1, size.width * size.height), 1e9)), isCancelled))
    }

    public func contents(of url: URL) -> PlatformMediaContents? {
        if let source { return source.contents(of: url) }
        guard url.isFileURL, let file = MediaDecodeFile(path: url.path) else { return nil }
        if let contents = seen(file) { return contents }
        guard let contents = read(url.path, file) else { return nil }
        lock.withLock {
            known.append((file.key, contents))
            if known.count > Self.maximumContents { known.removeFirst() }
        }
        return contents
    }

    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { open(url, audio: false).map { MediaDecodePictureReader($0, export?.isCancelled) } }

    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? {
        index == 0 ? open(url, audio: true).map { MediaDecodeSoundReader($0, export?.isCancelled) } : nil
    }

    private func seen(_ file: MediaDecodeFile) -> PlatformMediaContents? { lock.withLock { known.first { $0.key == file.key }?.contents } }

    private func read(_ path: String, _ file: MediaDecodeFile) -> PlatformMediaContents? {
        guard let timing = MediaDecodeWait.value({ self.client.timing(path: path, completion: $0) }) else { return nil }
        let metadata = MediaDecodeWait.value { self.client.metadata(path: path, completion: $0) }
        func length(_ track: MediaDecodeTiming.Track, _ info: MediaDecodeInfo) -> Double {
            track.duration > 0 ? track.duration + min(0, track.start) : info.durationSeconds - max(0, track.start)
        }
        func time(_ seconds: Double) -> PlatformVideoTime? { PlatformVideoTime(seconds: (max(0, seconds) * 1e9).rounded() / 1e9, timescale: Self.timescale) }
        var picture: PlatformMediaContents.Picture?, sound: PlatformMediaContents.Sound?
        if let track = timing.video {
            guard let info = open(file, audio: false)?.info, let start = time(track.start), let duration = time(length(track, info)) else { return nil }
            let size = CGSize(width: CGFloat((Double(info.width) * info.sampleAspectRatio).rounded()), height: CGFloat(info.height))
            picture = PlatformMediaContents.Picture(start: start, duration: duration, size: size, transform: info.turn, frameRate: info.frameRate)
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
        MediaDecodeWait.value(unless: export?.isCancelled) {
            self.client.open(input: MediaDecodeChunkInput(file), size: file.size, identity: file.key, audio: audio, hardware: export == nil && source?.seen(file)?.picture.map { $0.size.width * $0.size.height > 1920 * 1088 } == true, editPixels: audio ? 0 : export?.pixels ?? 0, prefetchVideo: true, completion: $0)
        }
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
        let target = time.seconds + Self.tolerance
        for step in Self.steps {
            let start = max(0, time.seconds - step)
            let position = step == 0 ? MediaTime(value: time.ticks, timescale: time.timescale) : MediaTime(seconds: start, preferredTimescale: MediaDecodeEditingSource.timescale)
            guard MediaDecodeWait.wait(unless: isCancelled, { self.stream.seek(to: position, completion: $0) }) == true else { return false }
            var shown: Shot?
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

    func read() -> PlatformMediaRead<Shot> { ready.isEmpty ? next() : .next(ready.removeFirst()) }

    private func next() -> PlatformMediaRead<Shot> {
        while true {
            switch MediaDecodeWait.result(unless: isCancelled, stream.read) {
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
        return MediaDecodeWait.wait(unless: isCancelled) { self.stream.seek(to: start, completion: $0) } == true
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
        switch MediaDecodeWait.result(unless: isCancelled, stream.read) {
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
