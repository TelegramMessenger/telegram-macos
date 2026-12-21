import XCTest
import Metal
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallVideoTests: XCTestCase {
    private func metrics(_ width: CGFloat, _ height: CGFloat, rotation: Float) -> CallVideo.VideoMetrics {
        return CallVideo.VideoMetrics(resolution: CGSize(width: width, height: height), rotationAngle: rotation, followsDeviceOrientation: false, sourceId: 0)
    }

    func testDisplayResolutionSwapsOnlyForQuarterTurns() {
        XCTAssertEqual(metrics(1280, 720, rotation: 0).displayResolution, CGSize(width: 1280, height: 720))
        XCTAssertEqual(metrics(1280, 720, rotation: Float.pi).displayResolution, CGSize(width: 1280, height: 720))
        XCTAssertEqual(metrics(1280, 720, rotation: Float.pi * 0.5).displayResolution, CGSize(width: 720, height: 1280))
        XCTAssertEqual(metrics(1280, 720, rotation: Float.pi * 3.0 / 2.0).displayResolution, CGSize(width: 720, height: 1280))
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
