import Foundation
@testable import PlatformServices
import XCTest

final class FixtureMovies: PlatformMediaDecoding {
    struct Movie {
        var frames = 0
        var step: (value: Int64, timescale: Int32) = (1, 10)
        var size = (width: 8, height: 4)
        var transform = AffineTransform()
        var look = PlatformVideoFrame.Look()
        var sounds: [(rate: Int, channels: Int, seconds: Double, sample: (Int, Int) -> Float)] = []
        var start: Int64 = 0
        var light: ((Int, Int) -> UInt8)?
        var tint: ((Int, Int, Int) -> UInt8)?
        var failsAfter = Int.max
        var soundTime: (Int) -> PlatformVideoTime? = { _ in nil }
    }

    var movies: [String: Movie] = [:]

    static func url(_ name: String) -> URL { URL(fileURLWithPath: "/fixture/\(name).mp4") }
    static func level(_ index: Int) -> UInt8 { UInt8(20 + index * 8) }

    private func movie(_ url: URL) -> Movie? { movies[url.deletingPathExtension().lastPathComponent] }

    func contents(of url: URL) -> PlatformMediaContents? {
        guard let movie = movie(url), let zero = PlatformVideoTime(ticks: 0, timescale: 1) else { return nil }
        let length = PlatformVideoTime(ticks: Int64(movie.frames) * movie.step.value, timescale: movie.step.timescale) ?? zero
        let picture = movie.frames == 0 ? nil : PlatformMediaContents.Picture(
            start: PlatformVideoTime(ticks: movie.start, timescale: movie.step.timescale) ?? zero, duration: length, size: CGSize(width: movie.size.width, height: movie.size.height), transform: movie.transform,
            frameRate: Double(movie.step.timescale) / Double(movie.step.value))
        let sounds = movie.sounds.compactMap { sound in
            PlatformVideoTime(ticks: Int64(sound.seconds * Double(sound.rate)), timescale: Int32(sound.rate)).flatMap {
                PlatformMediaContents.Sound(start: zero, duration: $0, sampleRate: sound.rate, channels: sound.channels)
            }
        }
        let longest = ([length] + sounds.map(\.duration)).max { $0.seconds < $1.seconds } ?? zero
        return PlatformMediaContents(duration: longest, picture: picture, sounds: sounds, title: "Title", locationStrings: ["+25-055/"])
    }

    private final class Pictures: PlatformMediaPictureReader {
        let movie: Movie
        var next: Int?

        init(_ movie: Movie) { self.movie = movie }

        func seek(to time: PlatformVideoTime) -> Bool {
            let step = Double(movie.step.value) / Double(movie.step.timescale)
            next = max(0, Int((time.seconds - Double(movie.start) / Double(movie.step.timescale)) / step) - 2)
            return true
        }

        private func tinted(_ tint: (Int, Int, Int) -> UInt8) -> [UInt8] {
            let width = (movie.size.width + 1) / 2, height = (movie.size.height + 1) / 2
            return (0 ..< 2).flatMap { plane in (0 ..< width * height).map { tint(plane, $0 % width, $0 / width) } }
        }

        func read() -> PlatformMediaRead<PlatformMediaPicture> {
            guard let index = next, index < movie.failsAfter else { return .failed }
            guard index < movie.frames else { return .ended }
            next = index + 1
            let count = PlatformVideoFrame.bytes(width: movie.size.width, height: movie.size.height), luma = movie.size.width * movie.size.height
            let light = movie.light.map { light in (0 ..< luma).map { light($0 % movie.size.width, $0 / movie.size.width) } }
            let planes = (light ?? [UInt8](repeating: FixtureMovies.level(index), count: luma)) + (movie.tint.map(tinted) ?? [UInt8](repeating: 128, count: count - luma))
            guard let frame = PlatformVideoFrame(width: movie.size.width, height: movie.size.height, look: movie.look, planes: planes),
                  let time = PlatformVideoTime(ticks: movie.start + Int64(index) * movie.step.value, timescale: movie.step.timescale) else { return .failed }
            return .next(PlatformMediaPicture(frame: frame, time: time))
        }
    }

    private final class Sounds: PlatformMediaSoundReader {
        let sound: (rate: Int, channels: Int, seconds: Double, sample: (Int, Int) -> Float)
        let time: (Int) -> PlatformVideoTime?
        var next: Int?

        init(_ movie: Movie, _ index: Int) { (sound, time) = (movie.sounds[index], movie.soundTime) }

        func seek(to time: PlatformVideoTime) -> Bool {
            next = Int(time.seconds * Double(sound.rate)) / 1024 * 1024
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaSound> {
            guard let start = next, let time = PlatformVideoTime(ticks: Int64(start), timescale: Int32(sound.rate)) else { return .failed }
            let end = min(start + 1024, Int(sound.seconds * Double(sound.rate)))
            guard end > start else { return .ended }
            next = end
            return .next(PlatformMediaSound(samples: (start ..< end).flatMap { index in (0 ..< sound.channels).map { sound.sample(index, $0) } }, time: self.time(start) ?? time))
        }
    }

    func openPictures(of url: URL) -> PlatformMediaPictureReader? { movie(url).map(Pictures.init) }
    func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { movie(url).map { Sounds($0, index) } }
}

final class FixtureSample {
    let frame: PlatformVideoFrame?
    let samples: [Float]
    let rate: Int
    let time: PlatformVideoTime

    init(frame: PlatformVideoFrame?, samples: [Float] = [], rate: Int = 0, time: PlatformVideoTime) {
        (self.frame, self.samples, self.rate, self.time) = (frame, samples, rate, time)
    }
}

final class FixtureMovieWriter: PlatformMovieWriter {
    let format: PlatformMovieFormat
    var frames: [(level: UInt8, time: Double)] = []
    var sound: [UInt8] = []
    var soundBeforeFrame: [Int] = []
    var end: Double?
    var isCancelled = false
    var refusals = 0
    var failsAt = Int.max
    var onFrame: (() -> Void)?
    func holdFirstFrame(_ started: DispatchSemaphore, _ resume: DispatchSemaphore) {
        onFrame = { [weak self] in
            guard self?.frames.count == 1 else { return }
            started.signal()
            resume.wait()
        }
    }

    init(_ format: PlatformMovieFormat) { self.format = format }

    func holdFirstFrame(_ started: DispatchSemaphore, _ resume: DispatchSemaphore) {
        onFrame = { [weak self] in
            guard self?.frames.count == 1 else { return }
            started.signal()
            resume.wait()
        }
    }

    func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer {
        if refusals > 0 {
            refusals -= 1
            return .skipped
        }
        guard frames.count < failsAt else { return .failed }
        frames.append((frame.planes[0], time.seconds))
        soundBeforeFrame.append(sound.count)
        onFrame?()
        return .written
    }

    func append(sound: [UInt8]) -> PlatformMovieAnswer {
        self.sound += sound
        return .written
    }

    func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
        self.end = end.seconds
        completed(true)
    }

    func cancel() { isCancelled = true }
}

extension PortableMediaEditing {
    static func fixture(_ movies: FixtureMovies, openMovie: @escaping PlatformMovieOpener = { _, _ in nil }) -> PortableMediaEditing {
        PortableMediaEditing(decoder: movies, pictures: HeadlessPictures(), samples: PlatformMediaSampleMaker(
            picture: { FixtureSample(frame: $0, time: $1) }, sound: { samples, _, rate, time in FixtureSample(frame: nil, samples: samples, rate: rate, time: time) }), openMovie: openMovie)
    }

    func pictures(_ composition: PlatformVideoComposition?) throws -> [(level: UInt8, time: Double)] {
        let reader = try XCTUnwrap(makeSampleReader(for: try XCTUnwrap(composition), audioChannels: 2))
        XCTAssertTrue(reader.start())
        var result: [(level: UInt8, time: Double)] = []
        while let sample = reader.nextSample(.video) as? FixtureSample { result.append((try XCTUnwrap(sample.frame).planes[0], sample.time.seconds)) }
        XCTAssertFalse(reader.failed)
        return result
    }

    func sound(_ composition: PlatformVideoComposition?, channels: Int = 2) throws -> (samples: [Float], rate: Int) {
        let reader = try XCTUnwrap(makeSampleReader(for: try XCTUnwrap(composition), audioChannels: channels))
        XCTAssertTrue(reader.start())
        var result: (samples: [Float], rate: Int) = ([], 0)
        while let sample = reader.nextSample(.audio) as? FixtureSample {
            XCTAssertEqual(sample.time.seconds, Double(result.samples.count / channels) / Double(sample.rate), accuracy: 1e-9)
            result = (result.samples + sample.samples, sample.rate)
        }
        XCTAssertFalse(reader.failed)
        return result
    }
}
