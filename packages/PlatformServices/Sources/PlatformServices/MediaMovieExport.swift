import Foundation

public typealias PlatformMovieOpener = (URL, PlatformMovieFormat) -> PlatformMovieWriter?
typealias MediaMovieOpener = (URL, PlatformMovieFormat, _ isCancelled: @escaping () -> Bool) -> PlatformMovieWriter?

struct MediaMovieSettings {
    var videoBitRate: Int?
    var sound: (rate: Int?, channels: Int, bitRate: Int?) = (nil, 2, nil)
}

final class MediaExportPlace {
    private static let turn = NSCondition()
    private static var line: [UUID] = []
    private static var free = PlatformMediaContents.helperBytes
    private let share: Int

    private init(_ share: Int) { self.share = share }

    deinit {
        Self.turn.withLock {
            Self.free += share
            Self.turn.broadcast()
        }
    }

    func keep(for composition: PortableMediaComposition) {
        Self.turn.withLock {
            if composition.place == nil {
                composition.place = self
                Self.turn.broadcast()
            }
        }
    }

    static func wait(for pictures: MediaPictures, until deadline: DispatchTime = .now() + 600, isCancelled: () -> Bool) -> MediaExportPlace? {
        let films = pictures.composition.pictures.map { Double($0.segments.lazy.compactMap(\.picture?.exportBytes).max() ?? 0) }
        let number = UUID(), all = Double(PlatformMediaContents.helperBytes)
        let share = Int(max(all / 4, min(all, films.reduce(Double(pictures.size.width * pictures.size.height * 24 + (10 << 20)), +))))
        turn.lock()
        line.append(number)
        defer {
            line.removeAll { $0 == number }
            turn.broadcast()
            turn.unlock()
        }
        while true {
            turn.unlock()
            let cancelled = isCancelled()
            turn.lock()
            guard !cancelled, DispatchTime.now() < deadline else { return nil }
            if let place = pictures.composition.place {
                pictures.composition.place = nil
                return place
            }
            if line.first == number, free >= share {
                free -= share
                return MediaExportPlace(share)
            }
            _ = turn.wait(until: Date(timeIntervalSinceNow: 0.05))
        }
    }
}

final class MediaMovieExport {
    static let patience = 15.0
    static let finishTimeout = 60.0
    private let url: URL
    private let openMovie: MediaMovieOpener
    private(set) var file: PlatformMovieFile?
    let isCancelled: () -> Bool
    var progress: (Double) -> Void = { _ in }

    init(for destination: URL, open: @escaping MediaMovieOpener, isCancelled: @escaping () -> Bool) {
        url = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        (openMovie, self.isCancelled) = (open, isCancelled)
    }

    private func open(_ format: PlatformMovieFormat) -> PlatformMovieWriter? {
        guard let writer = openMovie(url, format, isCancelled) else { return nil }
        if !(writer is PortableMovieWriter) {
            guard let opened = PlatformMovieFile(url, keepingOpen: true) else { writer.cancel(); return nil }
            file = opened
        }
        return writer
    }

    static func save(to url: URL, open: @escaping MediaMovieOpener, isCancelled: @escaping () -> Bool, _ write: (MediaMovieExport) -> Bool) -> Bool {
        let export = MediaMovieExport(for: url, open: open, isCancelled: isCancelled)
        defer { export.file?.discard() }
        return !isCancelled() && write(export) && !isCancelled() && export.file?.move(to: url) != nil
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
        let done = DispatchSemaphore(value: 0), result = MediaMovieResult(), deadline = DispatchTime.now() + Self.finishTimeout
        writer.finish(at: end) { succeeded in
            result.value = succeeded
            done.signal()
        }
        while done.wait(timeout: .now() + 0.02) == .timedOut {
            if isCancelled() || DispatchTime.now() >= deadline {
                writer.cancel()
                return false
            }
        }
        guard result.value else { return false }
        if let writer = writer as? PortableMovieWriter {
            file = writer.result
        } else {
            guard let opened = file, let saved = PlatformMovieFile(url), PlatformRegularFiles().sameFile(opened.identity, saved.identity) else { return false }
            file = saved
        }
        return !isCancelled() && file?.isCurrent == true
    }

    func run(_ composition: PortableMediaComposition, _ decoder: PlatformMediaDecoding, _ output: PlatformPictures, range: MediaSpan, settings: MediaMovieSettings) -> Bool {
        let range = range.clipped(to: MediaSpan(.zero, composition.length)), decoder = decoder.exporting(to: composition.renderSize, isCancelled: isCancelled)
        guard range.duration > .zero, let pictures = MediaPictures(composition, decoder, output, isCancelled: isCancelled) else { return false }
        let needsSound = composition.hasAudio(in: range)
        let mix = needsSound
            ? MediaSoundMix(composition, decoder, channels: settings.sound.channels, rate: settings.sound.rate, range: range) : nil
        guard mix != nil || !needsSound, let place = MediaExportPlace.wait(for: pictures, isCancelled: isCancelled) else { return false }
        defer { withExtendedLifetime(place) {} }
        var writer: PlatformMovieWriter?
        var time: MediaTicks? = range.start
        do {
            var first: PlatformVideoFrame?
            if case .placed = composition.rule { first = try pictures.frame(at: range.start) }
            let format = PlatformMovieFormat(width: pictures.size.width, height: pictures.size.height, look: first?.look ?? MediaPictures.look, soundRate: mix?.rate, videoKilobits: settings.videoBitRate.map { $0 / 1000 },
                                             audioKilobits: mix == nil ? nil : settings.sound.bitRate.map { $0 / 1000 }, soundChannels: mix?.channels ?? 1, expectedSeconds: range.duration.seconds)
            guard let opened = open(format) else { return false }
            writer = opened
            while let shown = time, shown < range.end {
                guard !isCancelled() else { return close(opened, at: nil, false) }
                let next = try first ?? pictures.frame(at: shown)
                first = nil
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
        let format = PlatformMovieFormat(width: size.width, height: size.height, look: first.frame.look, videoKilobits: bitRate.map { $0 / 1000 })
        guard let writer = open(format) else { return false }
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
