import XCTest
import PlatformServices
@testable import CallVideoLayer

final class CallVideoRendererTests: XCTestCase {
    private let layout = CallVideoFrame.PixelLayout.bgra(.init(width: 3, height: 2))
    private let pixels = CallVideoFrame.Pixels.bgra([
        20, 10, 1, 0, 20, 10, 2, 0, 20, 10, 3, 0, 99,
        20, 10, 4, 0, 20, 10, 5, 0, 20, 10, 6, 0
    ], stride: 13)

    func testPaddedBGRA() throws {
        let expected: [[UInt8]] = [[1,2,3,4,5,6], [4,1,5,2,6,3], [6,5,4,3,2,1], [3,6,2,5,1,4]]
        for (turn, red) in expected.enumerated() {
            let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: Float.pi * Float(turn) / 2))
            let image = try XCTUnwrap(frame.render(pixels))
            XCTAssertEqual(image.width, turn.isMultiple(of: 2) ? 3 : 2)
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(red.flatMap { [$0, 10, 20, 255] }))
        }
        let mirrored = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: .pi / 2, mirrorDirection: .horizontal))
        XCTAssertEqual(mirrored.render(pixels)?.pixels?.premultipliedRGBA, Data([6,3,5,2,4,1].flatMap { [UInt8($0), 10, 20, 255] }))
    }

    func testOddNV12() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 3, height: 1), uv: .init(width: 2, height: 1))))
        let image = frame.render(.nv12(y: [76, 76, 29], strideY: 3, uv: [84, 255, 255, 107], strideUV: 4))
        XCTAssertEqual(image?.pixels?.premultipliedRGBA, Data([255,0,0,255, 255,0,0,255, 0,0,255,255]))
        XCTAssertNil(frame.render(.nv12(y: [76, 76, 29], strideY: 3, uv: [84, 255, 255], strideUV: 4)))
        XCTAssertNil(frame.render(pixels))
        XCTAssertNil(CallVideoFrame(pixelLayout: .bgra(.init(width: .max, height: 1)))?.render(pixels))
        XCTAssertNil(CallVideoFrame(pixelLayout: layout, rotationAngle: .nan)?.render(pixels))
    }

    func testPresentationLifecycle() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout))
        var shown: [PlatformImage?] = []
        let video = CallVideoWindow { shown.append($0) }
        var callbacks = 0
        video.firstFrameRendered = { callbacks += 1 }
        let visible = PlatformWindowState(isVisible: true, isOrderedIn: true)
        video.display(frame, pixels: pixels)
        video.update(visible)
        video.display(frame, pixels: .bgra([], stride: 0))
        XCTAssertEqual(callbacks, 0)
        video.display(frame, pixels: pixels)
        XCTAssertEqual(video.videoMetrics, frame.metrics)
        XCTAssertEqual(callbacks, 1)
        video.update(.init(isVisible: true, isMinimized: true))
        video.display(frame, pixels: pixels)
        XCTAssertEqual(shown.count, 1)
        video.update(visible)
        video.update(visible)
        video.isPaused = true
        video.display(frame, pixels: pixels)
        XCTAssertEqual(shown, [shown.first ?? nil, shown.first ?? nil])
        video.close()
        video.close()
        video.isPaused = false
        video.update(visible)
        video.display(frame, pixels: pixels)
        XCTAssertNil(video.videoMetrics)
        XCTAssertEqual(shown.count, 3)
        XCTAssertNil(shown.last ?? nil)
    }
}
