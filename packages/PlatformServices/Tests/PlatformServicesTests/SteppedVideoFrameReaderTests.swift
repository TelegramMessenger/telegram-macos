import Foundation
import XCTest
@testable import PlatformServices

final class SteppedVideoFrameReaderTests: XCTestCase {
    private var position = 0
    private var rewinds = 0

    private func reader(frames: Int, rate: Double, fps: Int, canRewind: Bool = true) -> SteppedVideoFrameReader {
        SteppedVideoFrameReader(duration: 1, frameRate: rate, targetFps: fps, rewind: { [unowned self] in
            rewinds += 1
            position = 0
            return canRewind
        }, next: { [unowned self] in
            guard position < frames else { return nil }
            let width = position + 1
            position += 1
            return { PlatformImage(width: width, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(count: width * 4))) }
        })
    }

    private func shown(_ reader: SteppedVideoFrameReader, _ indexes: [Int]) -> [Int?] {
        indexes.map { index in reader.image(at: index).map { $0.width - 1 } }
    }

    func testAnIndexShowsTheFrameOfItsTimeAndAnEarlierOneStartsAgain() {
        let reader = reader(frames: 10, rate: 10, fps: 30)
        XCTAssertEqual(reader.frameCount, 30)
        XCTAssertEqual(shown(reader, [0, 1, 3, 8, 29]), [0, 0, 1, 2, 9])
        XCTAssertEqual(rewinds, 0)
        XCTAssertEqual(shown(reader, [4, 5]), [1, 1])
        XCTAssertEqual(rewinds, 1)
    }

    func testARateThatIsAHairTooLowRepeatsNoFrame() {
        let reader = reader(frames: 30, rate: Double(Float(30).nextDown), fps: 30)
        XCTAssertEqual(shown(reader, Array(0 ..< 30)), Array(0 ..< 30))
    }

    func testAnUnknownRateIsTakenForTheRateOfTheCaller() {
        let reader = reader(frames: 10, rate: 0, fps: 5)
        XCTAssertEqual(reader.frameCount, 5)
        XCTAssertEqual(shown(reader, [3, 4]), [3, 4])
    }

    func testAnIndexPastTheEndShowsTheLastFrameAndAFailedRewindNothing() {
        let reader = reader(frames: 3, rate: 10, fps: 10, canRewind: false)
        XCTAssertEqual(shown(reader, [7, 9, 0]), [2, 2, nil])
    }
}
