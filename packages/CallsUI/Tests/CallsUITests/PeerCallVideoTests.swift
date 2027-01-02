import XCTest
@testable import CallVideoLayer

final class PeerCallVideoTests: XCTestCase {
    func testLocalPreviewAndRemoteVideoKeepMacOSOrientationForBothLayouts() throws {
        let size = CallVideoFrame.Plane(width: 1281, height: 719)
        for layout in [CallVideoFrame.PixelLayout.bgra(size), .biPlanar(y: size, uv: .init(width: 641, height: 360))] {
            for (stream, mirrors) in [("remote video", [(false, false)]), ("local preview", [(true, false), (false, true), (true, true)])] {
                for turns in 0 ..< 4 {
                    for device in [nil, 0, 1, 2, 3] {
                        for (horizontal, vertical) in mirrors {
                            let shown = device ?? turns
                            let angle = Float(shown) * .pi / 2
                            var mirror: CallVideoFrame.MirrorDirection = horizontal ? .horizontal : []
                            if vertical { mirror.insert(.vertical) }
                            if let device, device != turns {
                                mirror = horizontal || vertical ? (device.isMultiple(of: 2) ? .horizontal : .vertical) : []
                            }
                            let label = "\(stream) \(turns) \(String(describing: device)) \(horizontal) \(vertical)"
                            let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, turns: turns, deviceTurns: device, horizontal: horizontal, vertical: vertical), label)
                            XCTAssertEqual([frame.pixelLayout == layout, frame.rotationAngle == angle, frame.mirrorDirection == mirror, frame.followsDeviceOrientation == (device != nil), frame.sourceId == (horizontal || vertical ? 1 : 0)], [true, true, true, true, true], label)
                            let turned = !shown.isMultiple(of: 2)
                            XCTAssertEqual(frame.metrics.displayResolution, turned ? CGSize(width: 719, height: 1281) : CGSize(width: 1281, height: 719), label)
                        }
                    }
                }
            }
        }
    }

    func testFramesRejectEmptyAndInconsistentPlanes() {
        let y = CallVideoFrame.Plane(width: 5, height: 3)
        for (width, height, isValid) in [(3, 2, true), (3, 3, true), (5, 3, true), (2, 2, false), (3, 1, false), (6, 2, false), (3, 4, false), (0, 0, false)] {
            XCTAssertEqual(CallVideoFrame(pixelLayout: .biPlanar(y: y, uv: .init(width: width, height: height))) != nil, isValid, "\(width)x\(height)")
        }
        for (width, height) in [(0, 3), (5, 0), (-1, 3)] {
            let plane = CallVideoFrame.Plane(width: width, height: height)
            XCTAssertNil(CallVideoFrame(pixelLayout: .bgra(plane)))
            XCTAssertNil(CallVideoFrame(pixelLayout: .biPlanar(y: plane, uv: plane)))
        }
    }
}
