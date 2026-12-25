import Foundation
@testable import PlatformServices
import XCTest

final class PortableVideoStillsTests: XCTestCase {
    private final class Screen: PlatformVideoSurface {
        func show(_ frame: PlatformVideoFrame) {}
        func clear() {}
        func setAspectFill(_ fill: Bool) {}
    }

    private final class Counted: PlatformMediaDecoding {
        private final class Reader: PlatformMediaPictureReader {
            let source: PlatformMediaPictureReader
            let owner: Counted

            init(_ source: PlatformMediaPictureReader, _ owner: Counted) { (self.source, self.owner) = (source, owner) }
            deinit { owner.closed() }

            func seek(to time: PlatformVideoTime) -> Bool { source.seek(to: time) }

            func read() -> PlatformMediaRead<PlatformMediaPicture> {
                owner.reads += 1
                owner.read(owner.reads)
                return source.read()
            }
        }

        let movies = FixtureMovies()
        var reads = 0
        var read: (Int) -> Void = { _ in }
        var closed: () -> Void = {}

        func contents(of url: URL) -> PlatformMediaContents? { movies.contents(of: url) }
        func openPictures(of url: URL) -> PlatformMediaPictureReader? { movies.openPictures(of: url).map { Reader($0, self) } }
        func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }
    }

    private let decoder = Counted()

    private func session(_ movie: FixtureMovies.Movie) throws -> PortableVideoEditSession {
        decoder.movies.movies["film"] = movie
        let player = PortableMediaPlayer(surface: Screen(), queue: .main, open: { _, _, _, _ in nil }, schedule: { _, _ in PlatformBlockObservation {} })
        return try XCTUnwrap(PortableVideoEditSession(url: FixtureMovies.url("film"), decoder: decoder, pictures: HeadlessPictures(), player: player))
    }

    private func patterned() -> FixtureMovies.Movie {
        var movie = FixtureMovies.Movie(frames: 30, step: (1, 30), size: (16, 8))
        movie.light = { x, y in UInt8(30 + x * 9 + y * 11) }
        return movie
    }

    private func stills(_ session: PortableVideoEditSession, _ composition: AnyObject) throws -> PortableVideoStills {
        try XCTUnwrap(PortableVideoStills(asset: session.nativeAsset, composition: composition))
    }

    private func read(_ stills: PortableVideoStills, _ ticks: [Int64], _ box: CGSize) -> [PlatformImage?] {
        let done = expectation(description: "stills")
        done.expectedFulfillmentCount = ticks.count
        var images: [Int64: PlatformImage] = [:]
        let request = stills.read(ticks: ticks, timescale: 30, maximumSize: box) { tick, image in
            images[tick] = image
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        request.cancel()
        return ticks.map { images[$0] }
    }

    private func bytes(_ image: PlatformImage?) throws -> [UInt8] { [UInt8](try XCTUnwrap(try XCTUnwrap(image).pixels).premultipliedRGBA) }

    func testEachStillIsTheFrameAtItsTime() throws {
        let session = try session(FixtureMovies.Movie(frames: 30, step: (1, 30), size: (16, 8)))
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        let stills = try stills(session, composition)
        XCTAssertEqual(try XCTUnwrap(stills.length).seconds, 1, accuracy: 1e-9)
        let images = read(stills, [0, 1, 7, 29, 30], CGSize(width: 16, height: 8))
        XCTAssertNil(images[4])
        let shown = try images.prefix(4).map { try bytes($0)[0] }
        XCTAssertEqual(shown, try [0, 1, 7, 29].map { try bytes(session.thumbnail(composition: composition, time: try XCTUnwrap(PlatformVideoTime(ticks: $0, timescale: 30)), maximumSize: CGSize(width: 16, height: 8)))[0] })
        XCTAssertEqual(Set(shown).count, 4)
    }

    func testStillsSeekToAFarTimeInsteadOfReadingUpToIt() throws {
        let session = try session(FixtureMovies.Movie(frames: 30, step: (1, 10), size: (16, 8)))
        let size = CGSize(width: 16, height: 8)
        let composition = try XCTUnwrap(session.composition(size: size, transform: AffineTransform()))
        let shown = try read(try stills(session, composition), [0, 60, 84], size).map { try bytes($0) }
        XCTAssertLessThan(decoder.reads, 14)
        XCTAssertEqual(shown, try [0, 60, 84].map { try bytes(session.thumbnail(composition: composition, time: try XCTUnwrap(PlatformVideoTime(ticks: $0, timescale: 30)), maximumSize: size)) })
        XCTAssertEqual(Set(shown).count, 3)
    }

    func testStillsAreCutTurnedAndMirroredAsTheEditorSetsThem() throws {
        let session = try session(patterned())
        let cut = AffineTransform(translationByX: -4, byY: 0), upright = AffineTransform()
        let turned = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 8, tY: -4), mirrored = AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: 12, tY: 0)
        var seen: [[UInt8]] = []
        for transform in [upright, cut, turned, mirrored] {
            let size = CGSize(width: 8, height: 8)
            let composition = try XCTUnwrap(session.composition(size: size, transform: transform))
            let image = try XCTUnwrap(read(try stills(session, composition), [0], size)[0])
            XCTAssertEqual([image.width, image.height], [8, 8])
            let expected = try XCTUnwrap(session.thumbnail(composition: composition, time: try XCTUnwrap(PlatformVideoTime(ticks: 0, timescale: 30)), maximumSize: size))
            XCTAssertEqual(try bytes(image), try bytes(expected))
            seen.append(try bytes(image))
        }
        XCTAssertEqual(Set(seen).count, 4)
    }

    func testStillsFitTheBoxAndNeverGrow() throws {
        let session = try session(patterned())
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        let stills = try stills(session, composition)
        for (box, expected) in [((8.0, 8.0), [8, 4]), ((100.0, 100.0), [16, 8]), ((11.0, 11.0), [10, 4])] {
            let image = try XCTUnwrap(read(stills, [0], CGSize(width: box.0, height: box.1))[0])
            XCTAssertEqual([image.width, image.height], expected)
        }
    }

    func testADamagedFilmAnswersEveryTimeWithWhatItHas() throws {
        var movie = FixtureMovies.Movie(frames: 60, step: (1, 30), size: (16, 8))
        movie.failsAfter = 10
        let session = try session(movie)
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        let images = read(try stills(session, composition), [0, 5, 20, 40, 2], CGSize(width: 16, height: 8))
        XCTAssertEqual(images.map { $0 != nil }, [true, true, false, false, true])
    }

    func testCancellingStopsTheDecodingInTheMiddleOfASeek() throws {
        var movie = FixtureMovies.Movie(frames: 60, step: (1, 30), size: (16, 8))
        movie.light = { _, _ in 100 }
        let session = try session(movie)
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        let reached = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0)
        let closed = expectation(description: "closed")
        decoder.read = { count in
            guard count == 5 else { return }
            reached.signal()
            released.wait()
        }
        decoder.closed = { closed.fulfill() }
        var answered: [Int64] = []
        let request = try stills(session, composition).read(ticks: [0, 57, 58], timescale: 30, maximumSize: CGSize(width: 16, height: 8)) { tick, _ in answered.append(tick) }
        XCTAssertEqual(reached.wait(timeout: .now() + 20), .success)
        request.cancel()
        released.signal()
        wait(for: [closed], timeout: 20)
        XCTAssertEqual(decoder.reads, 5)
        XCTAssertEqual(answered, [0])
    }

    func testAKeptCursorAsksTheNewCancelAndTheNewSkip() throws {
        let session = try session(patterned())
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()) as? PortableMediaComposition)
        let output = HeadlessPictures(), time = MediaTicks(index: 3, of: (1, 30))
        let first = try XCTUnwrap(MediaPictures(composition, decoder, output, isCancelled: { true }))
        XCTAssertThrowsError(try first.frame(at: time))
        let second = try XCTUnwrap(MediaPictures(composition, decoder, output, isCancelled: { false }, after: first))
        XCTAssertNotNil(second.firstCursor)
        XCTAssertTrue(second.firstCursor === first.firstCursor)
        XCTAssertNoThrow(try second.frame(at: time))
        let quick = try XCTUnwrap(MediaPictures(composition, decoder, output, longestSkip: 0.25, after: second))
        XCTAssertFalse(quick.firstCursor === second.firstCursor)
        XCTAssertEqual(quick.firstCursor?.longestSkip, MediaTicks(edit: 0.25))
        XCTAssertNoThrow(try quick.frame(at: time))
    }

    func testOnlyAPortableSessionHasStills() throws {
        let session = try session(patterned())
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))
        XCTAssertNil(PortableVideoStills(asset: self, composition: composition))
        XCTAssertNil(PortableVideoStills(asset: session.nativeAsset, composition: self))
    }
}
