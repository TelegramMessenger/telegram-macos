import XCTest
import Metal
import TelegramVoip
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallVideoTests: XCTestCase {
    func testLocalPreviewAndRemoteVideoKeepMacOSOrientationForBothLayouts() throws {
        typealias Orientation = OngoingCallVideoOrientation
        let orientations: [Orientation] = [.rotation0, .rotation90, .rotation180, .rotation270]
        let size = CallVideoFrame.Plane(width: 1281, height: 719)
        for layout in [CallVideoFrame.PixelLayout.bgra(size), .biPlanar(y: size, uv: .init(width: 641, height: 360))] {
            for (stream, mirrors) in [("remote video", [(false, false)]), ("local preview", [(true, false), (false, true), (true, true)])] {
                for orientation in orientations {
                    for device in [nil] + orientations.map(Optional.init) {
                        for (horizontal, vertical) in mirrors {
                            let shown = device ?? orientation
                            let angle = Float(orientations.firstIndex(of: shown) ?? 0) * .pi / 2
                            var mirror: CallVideoFrame.MirrorDirection = horizontal ? .horizontal : []
                            if vertical { mirror.insert(.vertical) }
                            if let device, device != orientation {
                                mirror = horizontal || vertical ? (device == .rotation90 || device == .rotation270 ? .vertical : .horizontal) : []
                            }
                            let label = "\(stream) \(orientation) \(String(describing: device)) \(horizontal) \(vertical)"
                            let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, orientation: orientation, deviceRelativeOrientation: device, mirrorHorizontally: horizontal, mirrorVertically: vertical), label)
                            XCTAssertEqual([frame.pixelLayout == layout, frame.rotationAngle == angle, frame.mirrorDirection == mirror, frame.followsDeviceOrientation == (device != nil), frame.sourceId == (horizontal || vertical ? 1 : 0)], [true, true, true, true, true], label)
                            let turned = shown == .rotation90 || shown == .rotation270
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
