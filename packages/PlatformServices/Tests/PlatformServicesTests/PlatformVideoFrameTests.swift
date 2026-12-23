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

    func testATurnedFrameSwapsItsSides() {
        func size(_ turn: PlatformVideoFrame.Turn) -> CGSize? { PlatformVideoFrame(width: 4, height: 2, look: .init(turn: turn), planes: [UInt8](repeating: 0, count: 12))?.displaySize }
        XCTAssertEqual(size(.none), CGSize(width: 4, height: 2))
        XCTAssertEqual(size(.quarter), CGSize(width: 2, height: 4))
        XCTAssertEqual(size(.half), CGSize(width: 4, height: 2))
        XCTAssertEqual(size(.threeQuarters), CGSize(width: 2, height: 4))
    }
}
