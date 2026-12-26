import XCTest
@testable import CallVideoCore

final class CallVideoPlacementTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 80, height: 40)

    func testAQuarterTurnSwapsTheSidesRoundTheSameCentre() {
        XCTAssertEqual(CallVideoPlacement(area: area, turns: 0, isMirrored: false).frame, area)
        XCTAssertEqual(CallVideoPlacement(area: area, turns: 2, isMirrored: false).frame, area)
        for turns in [1, 3] {
            let placement = CallVideoPlacement(area: area, turns: turns, isMirrored: false)
            XCTAssertEqual(placement.frame, CGRect(x: 20, y: -20, width: 40, height: 80))
            XCTAssertEqual(placement.rotation, .pi / 2 * CGFloat(turns))
        }
        XCTAssertEqual(CallVideoPlacement(area: CGRect(x: 10, y: 30, width: 20, height: 60), turns: 1, isMirrored: false).frame, CGRect(x: -10, y: 50, width: 60, height: 20))
    }

    func testAMirroredPictureIsFlippedAcross() {
        XCTAssertEqual(CallVideoPlacement(area: area, turns: 1, isMirrored: true).scaleX, -1)
        XCTAssertEqual(CallVideoPlacement(area: area, turns: 1, isMirrored: false).scaleX, 1)
    }

    func testTheBackdropFillsTheViewWhereThePictureLeavesItEmpty() throws {
        let wide = try XCTUnwrap(CallVideoBackdropLayout.area(in: CGSize(width: 64, height: 64), display: CGSize(width: 64, height: 36), fills: false))
        XCTAssertEqual(wide.height, 64)
        XCTAssertEqual(wide.width, 64 * 64 / 36, accuracy: 0.001)
        XCTAssertEqual(wide.midX, 32, accuracy: 0.001)
        XCTAssertEqual(CallVideoBackdropLayout.area(in: CGSize(width: 128, height: 64), display: CGSize(width: 64, height: 36), fills: false), CGRect(x: 0, y: -4, width: 128, height: 72))
        XCTAssertEqual(CallVideoBackdropLayout.area(in: CGSize(width: 64, height: 64), display: CGSize(width: 8, height: 16), fills: false), CGRect(x: 0, y: -32, width: 64, height: 128))
    }

    func testThereIsNoBackdropWhereItCannotBeSeen() {
        let bounds = CGSize(width: 64, height: 64)
        XCTAssertNil(CallVideoBackdropLayout.area(in: bounds, display: CGSize(width: 64, height: 64), fills: false), "the picture covers the view")
        XCTAssertNil(CallVideoBackdropLayout.area(in: bounds, display: CGSize(width: 64, height: 36), fills: true), "a filling picture covers it")
        XCTAssertNil(CallVideoBackdropLayout.area(in: CGSize(width: 64, height: 64.5), display: CGSize(width: 64, height: 64), fills: false), "less than a point of edge")
        XCTAssertNil(CallVideoBackdropLayout.area(in: .zero, display: CGSize(width: 64, height: 36), fills: false))
        XCTAssertNil(CallVideoBackdropLayout.area(in: bounds, display: .zero, fills: false))
    }

    func testTheBackdropOfAFlatFrameIsFlatAndSmall() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 640, height: 360))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: 0, deviceTurns: nil, horizontal: false, vertical: false))
        let chroma = layout.chroma.width * layout.chroma.height
        let source = CallVideoSource(frame: frame, pixels: .init(y: [UInt8](repeating: 235, count: 640 * 360), strideY: 640, u: [UInt8](repeating: 128, count: chroma), strideU: layout.chroma.width,
                                                                 v: [UInt8](repeating: 128, count: chroma), strideV: layout.chroma.width))
        let pixels = try XCTUnwrap(CallVideoBackdrop.pixels(of: source))
        XCTAssertEqual(pixels.count, CallVideoBackdrop.side * CallVideoBackdrop.side * 4)
        XCTAssertEqual(Array(pixels[0 ..< 4]), [120, 120, 120, 255])
        XCTAssertEqual(Array(pixels[(pixels.count - 4)...]), [120, 120, 120, 255])
        let full = try XCTUnwrap(frame.bitmap(source.pixels))
        XCTAssertEqual(CallVideoBackdrop.pixels(of: full), pixels, "reducing first gives the same backdrop for a flat picture")
    }

    func testABrokenFrameHasNoBackdrop() throws {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: 64, height: 36))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: 0, deviceTurns: nil, horizontal: false, vertical: false))
        let source = CallVideoSource(frame: frame, pixels: .init(y: [UInt8](repeating: 1, count: 10), strideY: 64, u: [], strideU: 32, v: [], strideV: 32))
        XCTAssertNil(CallVideoBackdrop.pixels(of: source))
    }
}
