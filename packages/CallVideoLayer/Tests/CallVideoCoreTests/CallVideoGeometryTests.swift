import XCTest
@testable import CallVideoCore

final class CallVideoGeometryTests: XCTestCase {
    func testDeviceRotationAndMirrorAxes() throws {
        let pixels = CallVideoFrame.PixelLayout.bgra(.init(width: 720, height: 480))
        let angles: [Float] = [0, .pi / 2, .pi, .pi * 3 / 2]
        for original in 0...3 {
            for device in [nil, 0, 1, 2, 3] as [Int?] {
                for flags in 0...3 {
                    let horizontal = flags & 1 != 0
                    let vertical = flags & 2 != 0
                    let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: pixels, turns: original, deviceTurns: device,
                                                             horizontal: horizontal, vertical: vertical))
                    let shown = device ?? original
                    XCTAssertEqual(frame.rotationAngle, angles[shown])
                    XCTAssertEqual(frame.followsDeviceOrientation, device != nil)
                    XCTAssertEqual(frame.sourceId, flags == 0 ? 0 : 1)
                    let axes = SIMD2<UInt32>(horizontal ? 1 : 0, vertical ? 1 : 0)
                    let rotated = SIMD2<UInt32>(shown % 2 == 0 ? 1 : 0, shown % 2 == 0 ? 0 : 1)
                    XCTAssertEqual(frame.mirrorAxes, flags == 0 || shown == original ? axes : rotated)
                }
            }
        }
        XCTAssertNil(CallVideoFrame(pixelLayout: pixels, turns: 4, deviceTurns: nil, horizontal: false, vertical: false))
    }

    func testTextureEdgesAndBlurThreshold() {
        let edge = CallVideoRenderLayout.textureInset(width: 638, height: 358, inset: 1)
        XCTAssertEqual(edge, SIMD2<Float>(1 / 640, 1 / 360))
        let bounds = CGSize(width: 100, height: 50)
        XCTAssertTrue(CallVideoRenderLayout.covers(bounds, fitted: CGSize(width: 99.5, height: 50)))
        XCTAssertFalse(CallVideoRenderLayout.covers(bounds, fitted: CGSize(width: 99, height: 50)))
        XCTAssertFalse(CallVideoRenderLayout.covers(.zero, fitted: .zero))
    }

    func testWindowOnSecondaryDisplayAndPointAnchor() {
        let screen = CGRect(x: -1600, y: -200, width: 1600, height: 900)
        let rect = CGRect(x: -1500, y: 200, width: 200, height: 120)
        XCTAssertEqual(CallWindowGeometry.local(rect, in: screen), [100, 380, 200, 120])
        XCTAssertEqual(CallWindowGeometry.local(CGRect(origin: rect.origin, size: .zero), in: screen), [100, 500, 0, 0])
        XCTAssertTrue(CallWindowGeometry.fits(rect.size))
        XCTAssertFalse(CallWindowGeometry.fits(CGSize(width: 201, height: 120)))
    }

    func testGroupCallWindowOffsetsSnapToBackingScaleGrid() {
        let size = CGSize(width: 400, height: 300)
        for (screen, scale, expected) in [(CGRect(x: 100, y: 50, width: 1001, height: 701), CGFloat(2), CGPoint(x: 400.5, y: 250.5)),
                                          (CGRect(x: 0, y: 0, width: 1001, height: 701), 1, CGPoint(x: 300, y: 200)),
                                          (CGRect(x: -100.25, y: 50.125, width: 1001, height: 701), 1, CGPoint(x: 199.75, y: 250.125)),
                                          (CGRect(x: -100.25, y: 50.125, width: 1001, height: 701), 2, CGPoint(x: 200.25, y: 250.625)),
                                          (CGRect(x: -100.25, y: 50.125, width: 399, height: 299), 1, CGPoint(x: -101.25, y: 49.125))] {
            let frame = CallWindowGeometry.centred(size, in: screen, backingScale: scale)
            XCTAssertEqual(frame, CGRect(origin: expected, size: size))
        }
        let screen = CGRect(x: -100.25, y: 50.125, width: 1001, height: 701)
        for scale in [CGFloat(0), -1] {
            XCTAssertEqual(CallWindowGeometry.centred(size, in: screen, backingScale: scale), CGRect(x: 200.25, y: 250.625, width: 400, height: 300))
        }
        XCTAssertEqual(CallWindowGeometry.centred(size, in: screen) { $0.rounded(.down) }.origin, CGPoint(x: 200, y: 250))
    }
}
