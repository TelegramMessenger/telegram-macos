import Foundation

public typealias PlatformMovieOpener = (URL, PlatformMovieFormat) -> PlatformMovieWriter?

struct MediaMovieSettings {
    var videoBitRate: Int?
    var sound: (rate: Int?, channels: Int, bitRate: Int?) = (nil, 2, nil)
}

final class MediaMovieExport {
    private static let patience = 15.0
    private let url: URL
    private let open: PlatformMovieOpener
    let isCancelled: () -> Bool
    var progress: (Double) -> Void = { _ in }

    init(_ url: URL, open: @escaping PlatformMovieOpener, isCancelled: @escaping () -> Bool) {
        (self.url, self.open, self.isCancelled) = (url, open, isCancelled)
    }

    private func write(_ body: () -> PlatformMovieAnswer) -> Bool {
        let deadline = PlatformClock.now + Self.patience
        while !isCancelled() {
            switch body() {
            case .written: return true
            case .failed: return false
            case .skipped:
                guard PlatformClock.now < deadline else { return false }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        return false
    }

    private func close(_ writer: PlatformMovieWriter, at end: PlatformVideoTime?, _ written: Bool) -> Bool {
        guard written, let end, !isCancelled() else {
            writer.cancel()
            return false
        }
        let done = DispatchSemaphore(value: 0), result = MediaMovieResult()
        writer.finish(at: end) { succeeded in
            result.value = succeeded
            done.signal()
        }
        while done.wait(timeout: .now() + 0.02) == .timedOut {
            if isCancelled() {
                writer.cancel()
                return false
            }
        }
        return result.value && !isCancelled()
    }

    func run(_ pictures: MediaPictures, _ decoder: PlatformMediaDecoding, range: MediaSpan, settings: MediaMovieSettings) -> Bool {
        let whole = MediaSpan(.zero, pictures.composition.length), range = range.clipped(to: whole)
        guard range.duration > .zero else { return false }
        let mix = pictures.composition.hasAudio
            ? MediaSoundMix(pictures.composition, decoder, channels: settings.sound.channels, rate: settings.sound.rate, range: range) : nil
        guard mix != nil || !pictures.composition.hasAudio else { return false }
        var writer: PlatformMovieWriter?
        var time: MediaTicks? = range.start
        do {
            var next = try pictures.frame(at: range.start)
            let format = PlatformMovieFormat(width: next.width, height: next.height, look: next.look, soundRate: mix?.rate, videoKilobits: settings.videoBitRate.map { $0 / 1000 },
                                             audioKilobits: mix == nil ? nil : settings.sound.bitRate.map { $0 / 1000 }, soundChannels: mix?.channels ?? 1, expectedSeconds: range.duration.seconds,
                                             cancellation: PlatformMovieCancellation(isCancelled))
            guard let opened = open(url, format) else { return false }
            writer = opened
            while let shown = time, shown < range.end {
                guard !isCancelled() else { return close(opened, at: nil, false) }
                if shown > range.start { next = try pictures.frame(at: shown) }
                guard let stamp = (shown - range.start).time, write({ opened.append(next, at: stamp) }) else { return close(opened, at: nil, false) }
                time = try pictures.time(after: shown)
                progress(((time ?? range.end) - range.start).seconds / range.duration.seconds)
                guard try write(mix, until: time ?? range.end, to: opened) else { return close(opened, at: nil, false) }
            }
            guard try write(mix, until: range.end, to: opened) else { return close(opened, at: nil, false) }
            return close(opened, at: range.duration.time, true)
        } catch {
            writer?.cancel()
            return false
        }
    }

    private func write(_ mix: MediaSoundMix?, until time: MediaTicks, to writer: PlatformMovieWriter) throws -> Bool {
        guard let mix else { return true }
        let limit = MediaSoundMix.sample(time, mix.rate)
        while mix.position < limit, let samples = try mix.read(min(MediaSoundMix.block, limit - mix.position)) {
            let bytes = MediaSoundMix.bytes(samples)
            guard write({ writer.append(sound: bytes) }) else { return false }
        }
        return true
    }

    func run(size: (width: Int, height: Int), count: Int, bitRate: Int?, frame: (Int) -> (frame: PlatformVideoFrame, time: PlatformVideoTime)?, end: () -> PlatformVideoTime?) -> Bool {
        guard let first = frame(0), (first.frame.width, first.frame.height) == size else { return false }
        let format = PlatformMovieFormat(width: size.width, height: size.height, look: first.frame.look, videoKilobits: bitRate.map { $0 / 1000 }, cancellation: PlatformMovieCancellation(isCancelled))
        guard let writer = open(url, format) else { return false }
        for index in 0 ..< count {
            guard !isCancelled(), let next = index == 0 ? first : frame(index), format.fits(next.frame),
                  write({ writer.append(next.frame, at: next.time) }) else { return close(writer, at: nil, false) }
        }
        return close(writer, at: end(), true)
    }
}

private final class MediaMovieResult {
    var value = false
}

extension MediaSoundMix {
    static func bytes(_ samples: [Float]) -> [UInt8] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(samples.count * 2)
        for sample in samples {
            let value = UInt16(bitPattern: Int16(max(-32768, min(32767, (sample * 32768).rounded()))))
            bytes.append(UInt8(truncatingIfNeeded: value))
            bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        return bytes
    }
}
