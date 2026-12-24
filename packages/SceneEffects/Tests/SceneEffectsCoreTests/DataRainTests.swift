import XCTest
@testable import SceneEffectsCore

final class DataRainTests: XCTestCase {
    func testFrameUsesRoundedPixelsAndShaderClock() throws {
        let frame = try XCTUnwrap(DataRain.frame(width: 111.25, height: 70.24, scale: 2, elapsed: 4, reduceMotion: false))
        XCTAssertEqual(frame.width, 223)
        XCTAssertEqual(frame.height, 140)
        XCTAssertEqual(frame.time, 3)
    }

    func testReducedMotionAndClockRollback() {
        for elapsed in [-1.0, 0, 2, 300] {
            XCTAssertEqual(DataRain.frame(width: 1, height: 1, scale: 1, elapsed: elapsed, reduceMotion: true)?.time, 0)
        }
        XCTAssertEqual(DataRain.frame(width: 1, height: 1, scale: 1, elapsed: -1, reduceMotion: false)?.time, 0)
    }

    func testInvalidAndOversizedSurfaces() {
        for value in [Double.nan, .infinity, -.infinity, -1, 0, 0.1, 8193] {
            XCTAssertNil(DataRain.frame(width: value, height: 1, scale: 1, elapsed: 0, reduceMotion: false))
            XCTAssertNil(DataRain.frame(width: 1, height: value, scale: 1, elapsed: 0, reduceMotion: false))
        }
        XCTAssertNil(DataRain.frame(width: 4097, height: 4096, scale: 1, elapsed: 0, reduceMotion: false))
        XCTAssertNotNil(DataRain.frame(width: 4096, height: 4096, scale: 1, elapsed: 0, reduceMotion: false))
        XCTAssertNil(DataRain.frame(width: 1, height: 1, scale: -1, elapsed: 0, reduceMotion: false))
        XCTAssertNil(DataRain.frame(width: 1, height: 1, scale: 1, elapsed: .nan, reduceMotion: false))
    }
}
