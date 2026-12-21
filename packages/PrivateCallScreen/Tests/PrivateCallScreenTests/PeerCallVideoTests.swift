import XCTest
import Metal
import TelegramVoip
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallVideoTests: XCTestCase {
    func testFramesDescribeOrientationAndMirroringForBothLayouts() throws {
        typealias Orientation = OngoingCallVideoOrientation
        let cases: [(orientation: Orientation, device: Orientation?, horizontal: Bool, vertical: Bool, quarters: Float, mirror: CallVideoFrame.MirrorDirection)] = [
            (.rotation0, nil, false, false, 0, []),
            (.rotation90, nil, true, false, 1, .horizontal),
            (.rotation180, nil, false, true, 2, .vertical),
            (.rotation270, nil, true, true, 3, [.horizontal, .vertical]),
            (.rotation90, .rotation90, true, false, 1, .horizontal),
            (.rotation90, .rotation0, false, true, 0, .horizontal),
            (.rotation0, .rotation90, true, false, 1, .vertical),
            (.rotation0, .rotation180, true, true, 2, .horizontal),
            (.rotation0, .rotation270, true, false, 3, .vertical),
            (.rotation0, .rotation270, false, false, 3, []),
        ]
        let size = CallVideoFrame.Plane(width: 1281, height: 719)
        for layout in [CallVideoFrame.PixelLayout.bgra(size), .biPlanar(y: size, uv: .init(width: 641, height: 360))] {
            for test in cases {
                let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, orientation: test.orientation, deviceRelativeOrientation: test.device, mirrorHorizontally: test.horizontal, mirrorVertically: test.vertical))
                XCTAssertEqual(frame.pixelLayout, layout)
                XCTAssertEqual(frame.rotationAngle, Float.pi * test.quarters / 2, "\(test)")
                XCTAssertEqual(frame.mirrorDirection, test.mirror, "\(test)")
                XCTAssertEqual(frame.followsDeviceOrientation, test.device != nil)
                XCTAssertEqual(frame.sourceId, test.horizontal || test.vertical ? 1 : 0)
                let isTurned = test.quarters == 1 || test.quarters == 3
                XCTAssertEqual(frame.metrics.displayResolution, isTurned ? CGSize(width: 719, height: 1281) : CGSize(width: 1281, height: 719), "\(test)")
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

    func testNativeMetricsFromDisplayAspect() {
        let landscape = try! XCTUnwrap(callVideoMetrics(displayAspect: 16.0 / 9.0))
        XCTAssertEqual(Double(landscape.displayResolution.width / landscape.displayResolution.height), 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(landscape.rotationAngle, 0)
        let portrait = try! XCTUnwrap(callVideoMetrics(displayAspect: 9.0 / 16.0))
        XCTAssertEqual(Double(portrait.displayResolution.width / portrait.displayResolution.height), 9.0 / 16.0, accuracy: 0.001)
        XCTAssertLessThan(portrait.displayResolution.width, portrait.displayResolution.height)
    }

    func testNativeMetricsRejectInvalidAspect() {
        XCTAssertNil(callVideoMetrics(displayAspect: 0))
        XCTAssertNil(callVideoMetrics(displayAspect: -1))
        XCTAssertNil(callVideoMetrics(displayAspect: .nan))
        XCTAssertNil(callVideoMetrics(displayAspect: .infinity))
    }

    func testVideoRenderersAreExclusivePerArchitecture() {
        let hasMetal = MTLCreateSystemDefaultDevice() != nil
        XCTAssertFalse(isMetalVideoRenderingAvailable && isNativeCallVideoRenderingAvailable)
        #if arch(arm64)
        XCTAssertEqual(isMetalVideoRenderingAvailable, hasMetal)
        XCTAssertFalse(isNativeCallVideoRenderingAvailable)
        #else
        XCTAssertFalse(isMetalVideoRenderingAvailable)
        XCTAssertEqual(isNativeCallVideoRenderingAvailable, hasMetal)
        #endif
    }
}

final class PeerCallVideoRequestsTests: XCTestCase {
    func testBeginOncePerDirection() {
        var requests = PeerCallVideoRequests()
        let incoming = requests.begin(isIncoming: true)
        XCTAssertNotNil(incoming)
        XCTAssertNil(requests.begin(isIncoming: true))
        let outgoing = requests.begin(isIncoming: false)
        XCTAssertNotNil(outgoing)
        XCTAssertNotEqual(incoming, outgoing)
    }

    func testCompleteClearsPending() {
        var requests = PeerCallVideoRequests()
        let token = requests.begin(isIncoming: true)!
        XCTAssertTrue(requests.complete(isIncoming: true, token: token))
        XCTAssertFalse(requests.complete(isIncoming: true, token: token))
        XCTAssertNotNil(requests.begin(isIncoming: true))
    }

    func testCancelledResponseIsIgnored() {
        var requests = PeerCallVideoRequests()
        let token = requests.begin(isIncoming: true)!
        requests.cancel(isIncoming: true)
        XCTAssertFalse(requests.complete(isIncoming: true, token: token))
    }

    func testStaleResponseAfterRestartIsIgnored() {
        var requests = PeerCallVideoRequests()
        let first = requests.begin(isIncoming: false)!
        requests.cancel(isIncoming: false)
        let second = requests.begin(isIncoming: false)!
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(requests.complete(isIncoming: false, token: first))
        XCTAssertTrue(requests.complete(isIncoming: false, token: second))
    }

    func testDirectionsAreIndependent() {
        var requests = PeerCallVideoRequests()
        let incoming = requests.begin(isIncoming: true)!
        let outgoing = requests.begin(isIncoming: false)!
        requests.cancel(isIncoming: true)
        XCTAssertTrue(requests.complete(isIncoming: false, token: outgoing))
        XCTAssertFalse(requests.complete(isIncoming: true, token: incoming))
    }
}

final class NativeCallVideoAspectTests: XCTestCase {
    func testReportedDisplayAspectWins() {
        XCTAssertEqual(nativeCallVideoDisplayAspect(reported: 9.0 / 16.0, fallback: 16.0 / 9.0), 9.0 / 16.0)
    }

    func testFallbackWhenNothingReported() {
        XCTAssertEqual(nativeCallVideoDisplayAspect(reported: 0, fallback: 16.0 / 9.0), 16.0 / 9.0)
        XCTAssertEqual(nativeCallVideoDisplayAspect(reported: -1, fallback: 4.0 / 3.0), 4.0 / 3.0)
        XCTAssertEqual(nativeCallVideoDisplayAspect(reported: .nan, fallback: 4.0 / 3.0), 4.0 / 3.0)
        XCTAssertEqual(nativeCallVideoDisplayAspect(reported: .infinity, fallback: 4.0 / 3.0), 4.0 / 3.0)
    }

    func testPortraitDisplayAspectGivesPortraitPip() {
        let metrics = callVideoMetrics(displayAspect: nativeCallVideoDisplayAspect(reported: 720.0 / 1280.0, fallback: 1280.0 / 720.0))
        let resolution = try! XCTUnwrap(metrics?.displayResolution)
        XCTAssertEqual(Double(resolution.width / resolution.height), 720.0 / 1280.0, accuracy: 0.001)
    }
}
