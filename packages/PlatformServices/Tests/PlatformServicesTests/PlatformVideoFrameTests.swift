import Foundation
import PlatformServices
import XCTest

final class PlatformVideoFrameTests: XCTestCase {
    func testFilteringPreservesUntintedChromaAndRefusesHDRConversion() {
        XCTAssertEqual(PlatformVideoFilter(format: .bgra, tinted: false, hdr: false), .copyBGRA)
        XCTAssertEqual(PlatformVideoFilter(format: .biplanar8, tinted: false, hdr: true), .chroma8)
        XCTAssertEqual(PlatformVideoFilter(format: .biplanar10, tinted: false, hdr: true), .chroma10)
        XCTAssertEqual(PlatformVideoFilter(format: .biplanar8, tinted: true, hdr: false), .convertToBGRA)
        XCTAssertEqual(PlatformVideoFilter(format: .other, tinted: false, hdr: false), .convertToBGRA)
        XCTAssertNil(PlatformVideoFilter(format: .biplanar10, tinted: true, hdr: false))
        XCTAssertNil(PlatformVideoFilter(format: .biplanar8, tinted: true, hdr: true))
        XCTAssertNil(PlatformVideoFilter(format: .bgra, tinted: false, hdr: true))
        XCTAssertNil(Platform.headless().makeVideoTransfer())
        XCTAssertNil(Platform.headless().makeVideoFramePool())
    }

    func testPaddedPlanesArePackedLineByLine() throws {
        let y: [UInt8] = [1, 2, 3, 90, 4, 5, 6, 90, 7, 8, 9], u: [UInt8] = [10, 11, 90, 12, 13], v: [UInt8] = [20, 21, 22, 23]
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 3, height: 3, y: y, u: u, v: v, strideY: 4, strideU: 3, strideV: 2))
        XCTAssertEqual(frame.planes, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 20, 21, 22, 23])
        XCTAssertEqual(frame, PlatformVideoFrame(width: 3, height: 3, planes: frame.planes))
    }

    func testPlanesThatAreTooShortAreRefused() {
        let y = [UInt8](repeating: 0, count: 16), chroma = [UInt8](repeating: 0, count: 4)
        func frame(_ y: [UInt8], _ u: [UInt8], _ strideY: Int, _ strideU: Int, width: Int = 4, height: Int = 4) -> PlatformVideoFrame? {
            PlatformVideoFrame(width: width, height: height, y: y, u: u, v: chroma, strideY: strideY, strideU: strideU, strideV: 2)
        }
        XCTAssertNotNil(frame(y, chroma, 4, 2))
        XCTAssertNil(frame(Array(y.dropLast()), chroma, 4, 2))
        XCTAssertNil(frame(y, Array(chroma.dropLast()), 4, 2))
        XCTAssertNil(frame(y, chroma, 3, 2))
        XCTAssertNil(frame(y, chroma, 0, 2))
        XCTAssertNil(frame(y, chroma, 4, -2))
        XCTAssertNil(frame(y, chroma, .max, 2))
        XCTAssertNil(frame(y, chroma, 4, 2, width: 0))
        XCTAssertNil(frame(y, chroma, 4, 2, width: PlatformVideoFrame.maximumEdge + 1))
        XCTAssertNil(PlatformVideoFrame(width: 4, height: 4, planes: y))
        XCTAssertNil(PlatformVideoFrame(width: .max, height: .max, planes: y))
    }

    func testPaddedNV12WithOddEdgesKeepsTheLastPairAndSeparatesChroma() throws {
        let pixels: [UInt8] = [1, 2, 3, 0, 0, 4, 5, 6, 0, 0, 7, 8, 9, 0, 0, 10, 20, 11, 21, 0, 12, 22, 13, 23]
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true, turn: .threeQuarters)
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 3, height: 3, look: look, nv12: pixels, stride: 5))
        XCTAssertEqual(frame.planes, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 20, 21, 22, 23])
        XCTAssertEqual(frame.look, look)
        for length in 0 ..< pixels.count {
            XCTAssertNil(PlatformVideoFrame(width: 3, height: 3, nv12: Array(pixels.prefix(length)), stride: 5))
        }
        for stride in [Int.min, -1, 0, 3, Int.max] {
            XCTAssertNil(PlatformVideoFrame(width: 3, height: 3, nv12: pixels, stride: stride))
        }
    }

    func testInvalidSizesAndTheLastPlaneAreCheckedBeforePacking() {
        for bad in [Int.min, -1, 0, PlatformVideoFrame.maximumEdge + 1, Int.max] {
            XCTAssertEqual(PlatformVideoFrame.bytes(width: bad, height: bad), 0)
            XCTAssertNil(PlatformVideoFrame(width: bad, height: 1, planes: []))
            XCTAssertNil(PlatformVideoFrame(width: 1, height: bad, nv12: [], stride: .max))
        }
        let bytes = [UInt8](repeating: 1, count: 9)
        XCTAssertNil(PlatformVideoFrame(width: 3, height: 3, y: bytes, u: bytes, v: [1, 2, 3], strideY: 3, strideU: 2, strideV: 2))
        XCTAssertNil(PlatformVideoFrame(width: 3, height: 3, y: bytes, u: bytes, v: bytes, strideY: 3, strideU: 2, strideV: .max))
    }

    func testATurnedFrameSwapsItsSides() {
        func size(_ turn: PlatformVideoFrame.Turn) -> CGSize? { PlatformVideoFrame(width: 4, height: 2, look: .init(turn: turn), planes: [UInt8](repeating: 0, count: 12))?.displaySize }
        XCTAssertEqual(size(.none), CGSize(width: 4, height: 2))
        XCTAssertEqual(size(.quarter), CGSize(width: 2, height: 4))
        XCTAssertEqual(size(.half), CGSize(width: 4, height: 2))
        XCTAssertEqual(size(.threeQuarters), CGSize(width: 2, height: 4))
    }

    func testSeekFrameNeedsTheMatchingDisplayUntilTimeout() {
        let frame = PlatformVideoFramePresentation(frameID: 17, enqueuedAt: 4)
        func ready(_ time: Double, _ id: UInt32?) -> Bool {
            frame.isReady(at: time, preventsCapture: false, displayedFrame: (true, id), isReadyForDisplay: unexpected(false))
        }
        XCTAssertTrue(ready(4, 17))
        XCTAssertFalse(ready(4.1, nil))
        XCTAssertFalse(ready(4.25.nextDown, 16))
        XCTAssertTrue(frame.isReady(at: 4.25, preventsCapture: unexpected(false), displayedFrame: unexpected((true, nil)), isReadyForDisplay: unexpected(false)))
    }

    func testSeekFrameFallbackQueriesOnlyReadinessAfterOneFrame() {
        XCTAssertNil(Platform.headless().makeVideoFrameDisplay(for: self, sample: Int.self))
        let delay = 1.0 / 30.0
        for id: UInt32? in [nil, 17] {
            let frame = PlatformVideoFramePresentation(frameID: id, enqueuedAt: 0)
            func ready(_ time: Double, _ ready: @autoclosure () -> Bool) -> Bool {
                frame.isReady(at: time, preventsCapture: id != nil, displayedFrame: unexpected((true, id)), isReadyForDisplay: ready())
            }
            XCTAssertFalse(ready(delay.nextDown, unexpected(false)))
            XCTAssertFalse(ready(delay, false))
            XCTAssertTrue(ready(delay, true))
            XCTAssertTrue(ready(0.25, unexpected(false)))
        }
    }

    func testDisplayCanDisableReadbackAfterEnqueue() {
        let frame = PlatformVideoFramePresentation(frameID: 17, enqueuedAt: 0)
        XCTAssertFalse(frame.isReady(at: 0, preventsCapture: false, displayedFrame: (false, nil), isReadyForDisplay: unexpected(false)))
        XCTAssertTrue(frame.isReady(at: 0.1, preventsCapture: false, displayedFrame: (false, nil), isReadyForDisplay: true))
    }

    private func unexpected<T>(_ value: T, file: StaticString = #filePath, line: UInt = #line) -> T {
        XCTFail("Unexpected display query", file: file, line: line)
        return value
    }
}
