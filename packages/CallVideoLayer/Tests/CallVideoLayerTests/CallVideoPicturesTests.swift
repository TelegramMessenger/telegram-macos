import XCTest
import SwiftSignalKit
import LoomCore
import CallParts
import CallVideoCore
@testable import CallVideoLayer

final class CallVideoPicturesTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int, value: UInt8, turns: Int = 0, cut: Int = 0) -> CallPicture {
        let chroma = (width + 1) / 2 * ((height + 1) / 2)
        let planes = CallPicture.Planes(width: width, height: height, y: Data(repeating: value, count: width * height - cut), strideY: width,
                                        u: Data(repeating: 128, count: chroma), strideU: (width + 1) / 2, v: Data(repeating: 128, count: chroma), strideV: (width + 1) / 2)
        return CallPicture(pixels: .planes(planes), turns: turns)
    }

    private func pump(_ seconds: Double = 0.5) {
        let done = expectation(description: "main queue")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testFramesOfACallArriveAsPicturesOfTheFittedSize() throws {
        let pipe = ValuePipe<CallPicture>()
        let video = CallVideoPictures(frames: pipe.signal())
        var small: [LoomPixelImage] = []
        var large: [LoomPixelImage] = []
        let stopSmall = video.watch(size: CGSize(width: 320, height: 180)) { small.append($0) }
        let stopLarge = video.watch(size: CGSize(width: 4000, height: 4000)) { large.append($0) }
        pipe.putNext(frame(640, 360, value: 235, turns: 1))
        pump()
        XCTAssertEqual([small.last?.width, small.last?.height], [320, 180])
        XCTAssertEqual([large.last?.width, large.last?.height], [640, 360])
        XCTAssertEqual(video.videoMetrics?.turns, 1)
        XCTAssertEqual(video.videoMetrics?.resolution, CGSize(width: 640, height: 360))
        let bytes = try XCTUnwrap(large.last?.pixels)
        XCTAssertEqual(Array(bytes[0 ..< 4]), [236, 234, 236, 255])
        stopSmall()
        stopLarge()
        XCTAssertFalse(video.isWatched)
    }

    func testAPausedStreamShowsNothingUntilItIsResumed() {
        let pipe = ValuePipe<CallPicture>()
        let video = CallVideoPictures(frames: pipe.signal())
        var shown = 0
        video.isPaused = true
        let stop = video.watch(size: CGSize(width: 64, height: 48)) { _ in shown += 1 }
        pipe.putNext(frame(64, 48, value: 50))
        pump()
        XCTAssertEqual(shown, 0)
        video.isPaused = false
        pump()
        XCTAssertEqual(shown, 1)
        stop()
    }

    func testABrokenFrameIsDroppedAndTheNextOneShows() {
        let pipe = ValuePipe<CallPicture>()
        let video = CallVideoPictures(frames: pipe.signal())
        var widths: [Int] = []
        let stop = video.watch(size: CGSize(width: 64, height: 48)) { widths.append($0.width) }
        pipe.putNext(frame(64, 48, value: 50, cut: 1))
        pump()
        XCTAssertTrue(widths.isEmpty)
        pipe.putNext(frame(64, 48, value: 60))
        pump()
        XCTAssertEqual(widths, [64])
        stop()
    }

    func testABackdropOfAnEarlierTurnIsNeverHandedToALaterWatcher() {
        let pipe = ValuePipe<CallPicture>()
        let video = CallVideoPictures(frames: pipe.signal())
        var first: [LoomPixelImage] = []
        let stopFirst = video.watch(size: CGSize(width: 64, height: 36), backdrop: { first.append($0) }, show: { _ in })
        pipe.putNext(frame(64, 36, value: 90))
        pump()
        XCTAssertEqual(first.count, 1)
        stopFirst()
        let stopPlain = video.watch(size: CGSize(width: 64, height: 36)) { _ in }
        pipe.putNext(frame(64, 36, value: 120, turns: 1))
        pump()
        var late: [LoomPixelImage] = []
        let stopLate = video.watch(size: CGSize(width: 64, height: 36), backdrop: { late.append($0) }, show: { _ in })
        XCTAssertTrue(late.isEmpty)
        pump()
        XCTAssertEqual(late.count, 1)
        stopPlain()
        stopLate()
    }
}
