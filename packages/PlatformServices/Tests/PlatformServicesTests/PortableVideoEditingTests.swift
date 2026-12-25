import Foundation
@testable import PlatformServices
import XCTest

final class PortableVideoEditingTests: XCTestCase {
    private final class Screen: PlatformVideoSurface {
        var fills = false
        func show(_ frame: PlatformVideoFrame) {}
        func clear() {}
        func setAspectFill(_ fill: Bool) { fills = fill }
    }

    private final class Playback: PlatformMoviePlayback {
        let url: URL
        var time = 0.0
        var isRunning = false
        var volume: Float = 1

        init(_ url: URL) { self.url = url }
        func play() { isRunning = true }
        func pause() { isRunning = false }
        func close() {}
        func setVolume(_ volume: Float) { self.volume = volume }
        func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void) {
            time = seconds
            completion(true)
        }
    }

    private static let sides: [[CGFloat]] = [[1, 0, 0, 1], [0, 1, -1, 0], [-1, 0, 0, -1], [0, -1, 1, 0], [-1, 0, 0, 1], [1, 0, 0, -1], [0, 1, 1, 0], [0, -1, -1, 0]]
    private static let turns: [AffineTransform] = sides.map { AffineTransform(m11: $0[0], m12: $0[1], m21: $0[2], m22: $0[3], tX: 0, tY: 0) }
    private let movies = FixtureMovies()
    private let screen = Screen()
    private var playback: Playback?
    private var send: ((PlatformMoviePlaybackEvent) -> Void)?
    private var plans: [() -> Void] = []
    private var writers: [FixtureMovieWriter] = []
    private var prepare: (FixtureMovieWriter) -> Void = { _ in }
    private var bytes: (PlatformMovieFormat) -> Int = { _ in 1 }

    private func session(_ movie: FixtureMovies.Movie, _ name: String = "film") -> PortableVideoEditSession? {
        movies.movies["film"] = movie
        let player = PortableMediaPlayer(surface: screen, queue: .main, open: { [unowned self] url, _, _, send in
            (playback, self.send) = (Playback(url), send)
            return playback
        }, schedule: { [unowned self] _, work in
            plans.append(work)
            return PlatformBlockObservation {}
        })
        return PortableVideoEditSession(url: FixtureMovies.url(name), decoder: movies, pictures: HeadlessPictures(), player: player)
    }

    private func film(_ frames: Int = 60) -> FixtureMovies.Movie {
        FixtureMovies.Movie(frames: frames, step: (1, 30), size: (16, 8), sounds: [(48000, 2, Double(frames) / 30, { _, _ in 0.5 })])
    }

    private func time(_ seconds: Double) throws -> PlatformVideoTime { try XCTUnwrap(PlatformVideoTime(seconds: seconds, timescale: 60000)) }

    private func upright(_ transform: AffineTransform, _ size: (width: Int, height: Int)) -> (transform: AffineTransform, size: CGSize) {
        let corner = transform.transform(CGPoint(x: CGFloat(size.width), y: CGFloat(size.height)))
        var result = transform
        result.append(AffineTransform(translationByX: max(0, -corner.x), byY: max(0, -corner.y)))
        return (result, CGSize(width: abs(corner.x), height: abs(corner.y)))
    }

    private func gray(_ image: PlatformImage?) throws -> [[Int]] {
        let image = try XCTUnwrap(image), bytes = [UInt8](try XCTUnwrap(image.pixels).premultipliedRGBA)
        return (0 ..< image.height).map { y in (0 ..< image.width).map { Int(bytes[(y * image.width + $0) * 4]) } }
    }

    private func pictures(_ session: PortableVideoEditSession, _ composition: AnyObject?) throws -> MediaPictures {
        try XCTUnwrap((session.nativeAsset as? PortableVideoAsset)?.open(try XCTUnwrap(composition)))
    }

    private func target() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("portable-cut-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func export(_ session: PortableVideoEditSession, size: CGSize = CGSize(width: 16, height: 8), transform: AffineTransform = AffineTransform(), from start: Double = 0, to end: Double,
                        limit: Int64 = 1000, url: URL) throws -> PortableVideoFileExport? {
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: try XCTUnwrap(session.composition(size: size, transform: transform)), output: url,
                                                                   startTime: try time(start), endTime: try time(end), maximumBytes: limit))
        return PortableVideoFileExport(request) { [unowned self] url, format in
            let writer = FixtureMovieWriter(format)
            prepare(writer)
            writers.append(writer)
            return FileManager.default.createFile(atPath: url.path, contents: Data(count: bytes(format))) ? writer : nil
        }
    }

    private func finish(_ export: PortableVideoFileExport?) throws -> Bool {
        let done = expectation(description: "export")
        var result = false
        try XCTUnwrap(export).start {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    func testTheSessionDescribesTheFilm() throws {
        let turn = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 8, tY: 0)
        var movie = film()
        movie.transform = turn
        let session = try XCTUnwrap(session(movie))
        XCTAssertEqual(session.duration, 2, accuracy: 1e-9)
        XCTAssertEqual(session.naturalSize, CGSize(width: 16, height: 8))
        XCTAssertEqual(session.transform, turn)
        XCTAssertNil(self.session(movie, "missing"))
        XCTAssertNil(self.session(FixtureMovies.Movie(sounds: [(48000, 1, 1, { _, _ in 0 })])))
    }

    func testACompositionNeedsASizeAndATransformThatCanBeUndone() throws {
        let session = try XCTUnwrap(session(film())), size = CGSize(width: 16, height: 8)
        XCTAssertNotNil(session.composition(size: size, transform: AffineTransform()))
        for edges in [CGSize(width: 0, height: 8), CGSize(width: 16, height: -8), CGSize(width: CGFloat.nan, height: 8), CGSize(width: 1e9, height: 1e9)] {
            XCTAssertNil(session.composition(size: edges, transform: AffineTransform()))
        }
        XCTAssertNil(session.composition(size: size, transform: AffineTransform(scaleByX: 0, byY: 1)))
        XCTAssertNil(session.composition(size: size, transform: AffineTransform(translationByX: .infinity, byY: 0)))
        XCTAssertFalse(session.configurePlayback(composition: session))
        XCTAssertNil(session.thumbnail(composition: session, time: try time(0), maximumSize: size))
    }

    func testThumbnailsShowTheChosenPart() throws {
        var movie = film()
        movie.light = { x, y in
            let part: Int = y / 4 * 2 + x / 8
            return UInt8(16 + part * 73)
        }
        let session = try XCTUnwrap(session(movie))
        var crop = AffineTransform(translationByX: -8, byY: -4)
        crop.append(AffineTransform(scaleByX: 2, byY: 2))
        let part = session.composition(size: CGSize(width: 16, height: 8), transform: crop)
        let shown = try gray(session.thumbnail(composition: try XCTUnwrap(part), time: try time(0.5), maximumSize: CGSize(width: 0, height: 0)))
        XCTAssertEqual([shown.count, shown[0].count], [8, 16])
        XCTAssertEqual([shown[4][8], shown[7][15]] as [Int], [255, 255])
        let turn = upright(Self.turns[1], movie.size)
        let turned = try gray(session.thumbnail(composition: try XCTUnwrap(session.composition(size: turn.size, transform: turn.transform)), time: try time(0.5), maximumSize: CGSize(width: 0, height: 0)))
        let corners: [Int] = [turned[1][1], turned[1][6], turned[14][1], turned[14][6]]
        XCTAssertEqual(corners, [170, 0, 255, 85])
        let whole = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 9), transform: AffineTransform(scaleByX: 1, byY: 1.125)))
        let small = try XCTUnwrap(session.thumbnail(composition: whole, time: try time(0.5), maximumSize: CGSize(width: 9, height: 9)))
        XCTAssertEqual([small.width, small.height], [9, 5])
        XCTAssertNil(session.thumbnail(composition: whole, time: try time(2), maximumSize: CGSize(width: 9, height: 9)))
    }

    func testPlacedFramesLookLikeRenderedOnes() throws {
        for look in [PlatformVideoFrame.Look(), .init(matrix: .bt601), .init(matrix: .bt709, isFullRange: true)] {
            for (index, turn) in Self.turns.enumerated() {
                var movie = film()
                (movie.size, movie.look) = ((32, 16), look)
                movie.light = { x, y in
                    let light: Int = 90 + x * 2 + y * 3
                    return UInt8(light)
                }
                movie.tint = { plane, x, y in
                    let tint: Int = plane == 0 ? 108 + x * 2 : 144 - y * 3
                    return UInt8(tint)
                }
                let session = try XCTUnwrap(session(movie)), whole = upright(turn, movie.size)
                for scale in [1, 2, 0.5] {
                    var transform = whole.transform
                    transform.append(AffineTransform(scaleByX: scale, byY: scale))
                    let size = CGSize(width: whole.size.width * scale, height: whole.size.height * scale)
                    let pictures = try pictures(session, session.composition(size: size, transform: transform))
                    let frame = try pictures.frame(at: .zero)
                    XCTAssertEqual(frame.look, look)
                    XCTAssertNotNil(try FixtureMoviesFrame.first(of: movies).placed(by: transform, width: Int(size.width), height: Int(size.height)))
                    let placed = [UInt8](try XCTUnwrap(frame.image?.pixels).premultipliedRGBA), rendered = [UInt8](try XCTUnwrap(try pictures.image(at: .zero)?.pixels).premultipliedRGBA)
                    XCTAssertEqual(placed.count, rendered.count)
                    var largest = 0
                    for y in 2 ..< frame.height - 2 {
                        for place in (y * frame.width + 2) * 4 ..< (y * frame.width + frame.width - 2) * 4 { largest = max(largest, abs(Int(placed[place]) - Int(rendered[place]))) }
                    }
                    XCTAssertLessThanOrEqual(largest, 5, "turn \(index), scale \(scale), \(look)")
                }
            }
        }
    }

    func testAFilmThatStartsLaterKeepsItsTimes() throws {
        var movie = film()
        movie.start = 15
        let session = try XCTUnwrap(session(movie)), film = try XCTUnwrap(playback)
        XCTAssertEqual(session.duration, 2, accuracy: 1e-9)
        send?(.ready(duration: 2.5))
        session.seek(time: try time(0.25), end: try time(1))
        XCTAssertEqual(film.time, 0.75, accuracy: 1e-9)
        var heard: [Double] = [], ends = 0
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        XCTAssertEqual(try XCTUnwrap(heard.last), 0.25, accuracy: 1e-9)
        film.time = 1.5
        let due = plans
        due.forEach { $0() }
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(try XCTUnwrap(heard.last), 1, accuracy: 1e-9)
        XCTAssertTrue(try finish(try export(session, from: 0.1, to: 0.2, url: target())))
        XCTAssertEqual(writers.first?.frames.map(\.level), (3 ..< 6).map(FixtureMovies.level))
    }

    func testPartsOutsideTheFilmAreBlack() throws {
        var movie = film()
        movie.light = { _, _ in 235 }
        let session = try XCTUnwrap(session(movie)), shift = AffineTransform(translationByX: 8, byY: 4)
        let pictures = try pictures(session, session.composition(size: CGSize(width: 32, height: 16), transform: shift))
        let rows = try gray(try pictures.frame(at: .zero).image)
        let places: [Int] = [rows[1][1], rows[8][16], rows[8][4], rows[14][16], rows[8][28]]
        XCTAssertEqual(places, [0, 255, 0, 0, 0])
        XCTAssertNil(try FixtureMoviesFrame.first(of: movies).placed(by: shift, width: 32, height: 16))
        XCTAssertNil(try FixtureMoviesFrame.first(of: movies).placed(by: AffineTransform(rotationByDegrees: 30), width: 4, height: 4))
    }

    func testTheSessionPlaysItsRangeWithoutSound() throws {
        let session = try XCTUnwrap(session(film())), film = try XCTUnwrap(playback)
        XCTAssertEqual(film.url, FixtureMovies.url("film"))
        XCTAssertTrue(screen.fills)
        XCTAssertTrue(session.playbackLayer() === screen)
        XCTAssertTrue(session.configurePlayback(composition: try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))))
        send?(.ready(duration: 2))
        session.seek(time: try time(0.5), end: try time(1.5))
        XCTAssertEqual(film.time, 0.5, accuracy: 1e-9)
        XCTAssertEqual(film.volume, 0)
        var heard: [Double] = [], ends = 0
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        XCTAssertTrue(film.isRunning)
        XCTAssertEqual(try XCTUnwrap(heard.last), 0.5, accuracy: 1e-9)
        film.time = 1.5
        let due = plans
        due.forEach { $0() }
        XCTAssertFalse(film.isRunning)
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(try XCTUnwrap(heard.last), 1.5, accuracy: 1e-9)
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        let count = heard.count
        session.stop()
        film.time = 1.6
        plans.forEach { $0() }
        XCTAssertEqual([heard.count, ends], [count, 1])
    }

    func testTheExportCutsTheRangeAndLeavesOutTheSound() throws {
        let session = try XCTUnwrap(session(film(20))), url = target()
        let cut = try XCTUnwrap(try export(session, from: 0.1, to: 0.3, url: url))
        XCTAssertEqual(cut.progress, 0)
        XCTAssertNil(cut.duration)
        var parts: [Double] = []
        prepare = { writer in writer.onFrame = { [weak cut] in cut.map { parts.append($0.progress) } } }
        XCTAssertTrue(try finish(cut))
        let writer = try XCTUnwrap(writers.first)
        XCTAssertEqual(writer.frames.map(\.level), (3 ..< 9).map(FixtureMovies.level))
        for (index, frame) in writer.frames.enumerated() { XCTAssertEqual(frame.time, Double(index) / 30, accuracy: 1e-6) }
        XCTAssertNil(writer.format.soundRate)
        XCTAssertEqual(try XCTUnwrap(writer.end), 0.2, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(cut.duration), 0.2, accuracy: 1e-6)
        XCTAssertEqual(cut.progress, 1)
        XCTAssertEqual(parts, parts.sorted())
        XCTAssertEqual(try XCTUnwrap(parts.last), 5.0 / 6, accuracy: 1e-6)
        XCTAssertFalse(try finish(cut))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let late = try XCTUnwrap(try export(session, from: 0.5, to: 9, url: target()))
        XCTAssertTrue(try finish(late))
        XCTAssertEqual(try XCTUnwrap(late.duration), 20.0 / 30 - 0.5, accuracy: 1e-6)
        XCTAssertNil(try export(session, from: 1, to: 2, url: target()))
    }

    func testALargePartIsWrittenSmaller() throws {
        var movie = film(2)
        movie.light = { x, _ in UInt8(16 + x * 13) }
        let session = try XCTUnwrap(session(movie))
        XCTAssertTrue(try finish(try export(session, size: CGSize(width: 1072, height: 536), transform: AffineTransform(scale: 67), to: 0.05, url: target())))
        XCTAssertTrue(try finish(try export(session, size: CGSize(width: 7, height: 5), transform: AffineTransform(), to: 0.05, url: target())))
        XCTAssertTrue(try finish(try export(session, size: CGSize(width: 704, height: 704), transform: AffineTransform(scaleByX: 44, byY: 88), to: 0.05, url: target())))
        XCTAssertEqual(writers.map(\.format.width), [480, 6, 480])
        XCTAssertEqual(writers.map(\.format.height), [240, 4, 480])
        XCTAssertEqual(writers[0].frames[0].level, 16)
    }

    func testATooLargeFileIsWrittenAgainWithFewerBits() throws {
        let session = try XCTUnwrap(session(film(30))), size = CGSize(width: 480, height: 480), transform = AffineTransform(scaleByX: 30, byY: 60), url = target()
        bytes = { ($0.videoKilobits ?? 0) * 125 * 3 / 2 }
        XCTAssertTrue(try finish(try export(session, size: size, transform: transform, to: 1, limit: 50000, url: url)))
        XCTAssertEqual(writers.map(\.format.videoKilobits), [360, 240])
        XCTAssertEqual(try Data(contentsOf: url).count, 45000)
        writers = []
        XCTAssertTrue(try finish(try export(session, size: size, transform: transform, to: 1, limit: 2 << 20, url: target())))
        XCTAssertEqual(writers.map(\.format.videoKilobits), [829])
        writers = []
        bytes = { _ in 60000 }
        let stubborn = target(), again = try export(session, size: size, transform: transform, to: 1, limit: 50000, url: stubborn)
        prepare = { writer in writer.onFrame = { [weak again] in again.map { XCTAssertLessThan($0.progress, 1) } } }
        XCTAssertFalse(try finish(again))
        XCTAssertEqual(writers.count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stubborn.path))
    }

    func testFailedAndCancelledExportsLeaveNoFile() throws {
        let session = try XCTUnwrap(session(film(10))), failed = target()
        prepare = { $0.failsAt = 2 }
        let broken = try export(session, to: 0.3, url: failed)
        XCTAssertFalse(try finish(broken))
        XCTAssertNil(broken?.duration)
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))

        let early = try export(session, to: 0.3, url: target())
        early?.cancel()
        writers = []
        XCTAssertFalse(try finish(early))
        XCTAssertTrue(writers.isEmpty)

        let kept = target()
        try Data([7]).write(to: kept)
        XCTAssertFalse(try finish(try export(session, to: 0.3, url: kept)))
        XCTAssertEqual(try Data(contentsOf: kept), Data([7]))

        for isReleased in [false, true] {
            let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), stopped = target(), done = expectation(description: "stopped")
            prepare = { writer in
                writer.onFrame = { [weak writer] in
                    guard writer?.frames.count == 1 else { return }
                    started.signal()
                    resume.wait()
                }
            }
            writers = []
            var running = try export(session, to: 0.3, url: stopped)
            running?.start {
                XCTAssertFalse($0)
                done.fulfill()
            }
            XCTAssertEqual(started.wait(timeout: .now() + 20), .success)
            if isReleased { running = nil } else { running?.cancel() }
            resume.signal()
            wait(for: [done], timeout: 20)
            XCTAssertFalse(FileManager.default.fileExists(atPath: stopped.path))
            XCTAssertEqual(writers.first?.frames.count, 1)
            XCTAssertEqual(writers.first?.isCancelled, true)
            if !isReleased { XCTAssertNil(running?.duration) }
        }
    }

    func testAnExportTakesOnlyItsOwnFilmAndComposition() throws {
        let session = try XCTUnwrap(session(film())), composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        let source = try XCTUnwrap(PortableMediaComposition(url: FixtureMovies.url("film"), decoder: movies))
        for (asset, composition) in [(session, composition), (session.nativeAsset, session), (session.nativeAsset, source)] as [(AnyObject, AnyObject)] {
            let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: asset, composition: composition, output: target(), start: 0, end: 1, maximumBytes: 1))
            XCTAssertNil(PortableVideoFileExport(request) { _, format in FixtureMovieWriter(format) })
        }
    }
}

private enum FixtureMoviesFrame {
    static func first(of movies: FixtureMovies) throws -> PlatformVideoFrame {
        let reader = try XCTUnwrap(movies.openPictures(of: FixtureMovies.url("film")))
        XCTAssertTrue(reader.seek(to: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 1))))
        guard case let .next(picture) = reader.read() else { throw MediaDecodingFailure() }
        return picture.frame
    }
}
