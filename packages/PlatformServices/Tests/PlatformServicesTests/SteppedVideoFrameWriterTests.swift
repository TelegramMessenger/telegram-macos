import Foundation
import XCTest
@testable import PlatformServices

final class SteppedVideoFrameWriterTests: XCTestCase {
    private final class File {
        var asked: [Int] = []
        var prepared = 0
        var written: [(width: Int, time: PlatformVideoTime)] = []
        var end: PlatformVideoTime?
        var cancels = 0
        var refusals = 0
        var fails = false
        var isSaved = true

        func open(_ width: Int, _ height: Int, _ bitRate: Int) -> PlatformVideoFrameFile? {
            asked = [width, height, bitRate]
            return PlatformVideoFrameFile(prepare: { [self] image, time in
                prepared += 1
                return { [self] in
                    if fails { return .failed }
                    if refusals > 0 {
                        refusals -= 1
                        return .skipped
                    }
                    written.append((image.width, time))
                    return .written
                }
            }, finish: { [self] time, completed in
                end = time
                DispatchQueue.global().async { completed(self.isSaved) }
            }, cancel: { [self] in cancels += 1 })
        }
    }

    private let file = File()
    private var url = URL(fileURLWithPath: "")
    private var pauses = 0
    private var isThere: Bool { FileManager.default.fileExists(atPath: url.path) }

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("frames-\(UUID().uuidString).mp4")
        try Data([1]).write(to: url)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    private func writer(_ size: CGSize = CGSize(width: 64, height: 48), fps: Int = 30) -> SteppedVideoFrameWriter? {
        SteppedVideoFrameWriter(url: url, size: size, fps: fps, pause: { [unowned self] in pauses += 1 }, open: file.open)
    }

    private func image(_ width: Int, _ height: Int = 1, level: UInt8 = 255) throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: level, count: width * height * 4))))
    }

    func testEveryFrameHasTheTimeOfItsIndexAndTheLastOneLastsUntilTheEnd() throws {
        let writer = try XCTUnwrap(writer())
        for index in [0, 1, 4] { XCTAssertTrue(writer.append(try image(index + 1), atFrame: index)) }
        XCTAssertTrue(writer.finish(frameCount: 6))
        XCTAssertEqual(file.written.map(\.width), [1, 2, 5])
        XCTAssertEqual(file.written.map(\.time.seconds), [0, 1 / 30.0, 4 / 30.0])
        XCTAssertEqual(file.end?.seconds, 0.2)
        XCTAssertEqual(file.cancels, 0)
        XCTAssertTrue(isThere)
    }

    func testTheBitRateGrowsWithThePictureFromTwoMegabits() throws {
        XCTAssertNotNil(writer(CGSize(width: 64, height: 48)))
        XCTAssertEqual(file.asked, [64, 48, 2_000_000])
        XCTAssertNotNil(writer(CGSize(width: 1920.9, height: 1080)))
        XCTAssertEqual(file.asked, [1920, 1080, 8_294_400])
    }

    func testAFrameWaitsForABusyEncoderAndIsPreparedOnce() throws {
        let writer = try XCTUnwrap(writer())
        file.refusals = 3
        XCTAssertTrue(writer.append(try image(1), atFrame: 0))
        XCTAssertEqual([pauses, file.prepared, file.written.count], [3, 1, 1])
    }

    func testAStuckEncoderFailsInTheEnd() throws {
        let writer = try XCTUnwrap(writer())
        file.refusals = .max
        XCTAssertFalse(writer.append(try image(1), atFrame: 0))
        XCTAssertEqual(pauses, 3000)
    }

    func testFramesComeInOrder() throws {
        let writer = try XCTUnwrap(writer())
        XCTAssertTrue(writer.append(try image(1), atFrame: 3))
        XCTAssertFalse(writer.append(try image(1), atFrame: 3))
        XCTAssertFalse(writer.append(try image(1), atFrame: 2))
        file.fails = true
        XCTAssertFalse(writer.append(try image(1), atFrame: 4))
        XCTAssertEqual(file.written.count, 1)
    }

    func testAnUnfinishedFilmLeavesNoFile() throws {
        var writer = writer()
        writer?.cancel()
        writer?.cancel()
        XCTAssertFalse(isThere)
        XCTAssertEqual(file.cancels, 1)
        XCTAssertEqual(writer?.append(try image(1), atFrame: 0), false)
        XCTAssertEqual(writer?.finish(frameCount: 1), false)

        try Data([1]).write(to: url)
        writer = self.writer()
        writer = nil
        XCTAssertFalse(isThere)
        XCTAssertEqual(file.cancels, 2)
    }

    func testAFilmThatCannotBeFinishedLeavesNoFile() throws {
        let empty = try XCTUnwrap(writer())
        XCTAssertFalse(empty.finish(frameCount: 1))
        XCTAssertFalse(isThere)

        try Data([1]).write(to: url)
        let short = try XCTUnwrap(writer())
        XCTAssertTrue(short.append(try image(1), atFrame: 5))
        XCTAssertFalse(short.finish(frameCount: 5))
        XCTAssertFalse(isThere)
        XCTAssertNil(file.end)

        try Data([1]).write(to: url)
        file.isSaved = false
        let lost = try XCTUnwrap(writer())
        XCTAssertTrue(lost.append(try image(1), atFrame: 0))
        XCTAssertFalse(lost.finish(frameCount: 1))
        XCTAssertFalse(isThere)
        XCTAssertEqual(file.cancels, 2)
    }

    func testASizeOrARateOfNothingOpensNoFile() {
        for size in [CGSize(width: 0, height: 10), CGSize(width: 10, height: -1), CGSize(width: CGFloat.nan, height: 10), CGSize(width: CGFloat.infinity, height: 10)] { XCTAssertNil(writer(size)) }
        XCTAssertNil(writer(fps: 0))
        XCTAssertEqual(file.asked, [])
    }

    func testAMovieWriterGetsThePicturesInTheSizeOfTheFilm() throws {
        var movie: FixtureMovieWriter?
        let writer = try XCTUnwrap(SteppedVideoFrameWriter(url: url, size: CGSize(width: 16, height: 8), fps: 30, openMovie: { [url] in
            XCTAssertEqual($0, url)
            movie = FixtureMovieWriter($1)
            return movie
        }))
        XCTAssertEqual(movie?.format, PlatformMovieFormat(width: 16, height: 8, look: .init(), videoKilobits: 2000))
        XCTAssertTrue(writer.append(try image(16, 8, level: 255), atFrame: 0))
        XCTAssertTrue(writer.append(try image(32, 16, level: 255), atFrame: 1))
        XCTAssertTrue(writer.finish(frameCount: 2))
        XCTAssertEqual(movie?.frames.map(\.level), [235, 235])
        XCTAssertEqual(movie?.frames.map(\.time), [0, 1 / 30.0])
        XCTAssertEqual(movie?.end, 2 / 30.0)
        XCTAssertNil(SteppedVideoFrameWriter(url: url, size: CGSize(width: 16, height: 8), fps: 30, openMovie: { _, _ in nil }))
    }
}
