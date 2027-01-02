import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

final class PortableVideoEditingTests: XCTestCase {
    private static let sides: [[CGFloat]] = [[1, 0, 0, 1], [0, 1, -1, 0], [-1, 0, 0, -1], [0, -1, 1, 0], [-1, 0, 0, 1], [1, 0, 0, -1], [0, 1, 1, 0], [0, -1, -1, 0]]
    private static let turns: [AffineTransform] = sides.map { AffineTransform(m11: $0[0], m12: $0[1], m21: $0[2], m22: $0[3], tX: 0, tY: 0) }
    private let movies = FixtureMovies()

    private func session(_ movie: FixtureMovies.Movie, _ name: String = "film", _ bench: PortableMediaPlayerTests.Bench = .init()) -> PortableVideoEditSession? {
        (movies.movies["film"], bench.movies.movies["film"]) = (movie, movie)
        return PortableVideoEditSession(url: FixtureMovies.url(name), decoder: movies, pictures: HeadlessPictures(), player: bench.player)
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
                    XCTAssertNotNil(try movies.firstFrame().placed(by: transform, width: Int(size.width), height: Int(size.height)))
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
        let bench = PortableMediaPlayerTests.Bench(), session = try XCTUnwrap(session(movie, "film", bench))
        XCTAssertEqual(session.duration, 2, accuracy: 1e-9)
        session.seek(time: try time(0.25), end: try time(1))
        XCTAssertEqual(bench.player.currentTime, 0.75, accuracy: 1e-9)
        var heard: [Double] = [], ends = 0
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        XCTAssertEqual(try XCTUnwrap(heard.last), 0.25, accuracy: 1e-9)
        bench.wait { bench.isRunning }
        bench.clock.run(0.75)
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(try XCTUnwrap(heard.last), 1, accuracy: 1e-9)
    }

    func testPartsOutsideTheFilmAreBlack() throws {
        var movie = film()
        movie.light = { _, _ in 235 }
        let session = try XCTUnwrap(session(movie)), shift = AffineTransform(translationByX: 8, byY: 4)
        let pictures = try pictures(session, session.composition(size: CGSize(width: 32, height: 16), transform: shift))
        let rows = try gray(try pictures.frame(at: .zero).image)
        let places: [Int] = [rows[1][1], rows[8][16], rows[8][4], rows[14][16], rows[8][28]]
        XCTAssertEqual(places, [0, 255, 0, 0, 0])
        XCTAssertNil(try movies.firstFrame().placed(by: shift, width: 32, height: 16))
        XCTAssertNil(try movies.firstFrame().placed(by: AffineTransform(rotationByDegrees: 30), width: 4, height: 4))
    }

    func testTheSessionPlaysItsRangeWithoutSound() throws {
        let bench = PortableMediaPlayerTests.Bench(), session = try XCTUnwrap(session(film(), "film", bench))
        XCTAssertEqual(bench.screen.fills, true)
        XCTAssertTrue(session.playbackLayer() === bench.screen)
        XCTAssertTrue(session.configurePlayback(composition: try XCTUnwrap(session.composition(size: CGSize(width: 16, height: 8), transform: AffineTransform()))))
        session.seek(time: try time(0.5), end: try time(1.5))
        XCTAssertEqual(bench.player.currentTime, 0.5, accuracy: 1e-9)
        XCTAssertTrue(bench.player.isMuted)
        var heard: [Double] = [], ends = 0
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        XCTAssertEqual(try XCTUnwrap(heard.last), 0.5, accuracy: 1e-9)
        bench.wait { bench.isRunning }
        bench.clock.run(1)
        XCTAssertFalse(bench.isRunning)
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(try XCTUnwrap(heard.last), 1.5, accuracy: 1e-9)
        session.play(progress: { heard.append($0) }, ended: { ends += 1 })
        let count = heard.count
        session.stop()
        bench.seek(to: 1.6)
        bench.clock.run(5)
        XCTAssertEqual([heard.count, ends], [count, 1])
    }

    func testALargePartFitsIntoABoxWithEvenEdges() throws {
        let session = try XCTUnwrap(session(film(2)))
        let sizes = try [(1072, 536), (7, 5), (704, 704)].map { width, height in
            let part = try XCTUnwrap(session.composition(size: CGSize(width: width, height: height), transform: AffineTransform()) as? PortableMediaComposition)
            return part.fitted(within: CGSize(width: 480, height: 480))?.renderSize
        }
        XCTAssertEqual(sizes, [CGSize(width: 480, height: 240), CGSize(width: 6, height: 4), CGSize(width: 480, height: 480)])
    }
}
