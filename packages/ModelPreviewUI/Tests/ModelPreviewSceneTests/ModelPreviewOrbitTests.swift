import Foundation
import XCTest
import PlatformServices

final class ModelPreviewOrbitTests: XCTestCase {
    func testFramingFitsSphereInFrustum() {
        let radius: Float = 2
        let fov: Float = 40
        for aspect: Float in [0.5, 1, 2] {
            let distance = PlatformModelCameraState.framingDistance(radius: radius, fieldOfView: fov, aspect: aspect, margin: 1)
            let vertical = fov * .pi / 180
            let horizontal = 2 * atan(tan(vertical / 2) * aspect)
            let narrowest = min(vertical, horizontal)
            XCTAssertEqual(sin(narrowest / 2) * distance, radius, accuracy: 0.0001)
        }
        XCTAssertGreaterThan(PlatformModelCameraState.framingDistance(radius: 1, fieldOfView: 40, aspect: 0.5), PlatformModelCameraState.framingDistance(radius: 1, fieldOfView: 40, aspect: 2))
    }

    func testOrbitPositionKeepsDistanceAndClampsPitch() {
        var orbit = PlatformModelCameraState(radius: 1, fieldOfView: 35, aspect: 1.5)
        XCTAssertEqual(length(orbit.position - orbit.target), orbit.distance, accuracy: 0.0001)
        orbit.rotate(dx: 120, dy: 10_000)
        XCTAssertLessThanOrEqual(orbit.pitch, PlatformModelCameraState.maxPitch)
        XCTAssertEqual(length(orbit.position - orbit.target), orbit.distance, accuracy: 0.0001)
        XCTAssertEqual(dot(orbit.right, orbit.direction), 0, accuracy: 0.0001)
        XCTAssertEqual(dot(orbit.up, orbit.direction), 0, accuracy: 0.0001)
        orbit.rotate(dx: 0, dy: -100_000)
        XCTAssertGreaterThanOrEqual(orbit.pitch, -PlatformModelCameraState.maxPitch)
    }

    func testZoomIsClampedAndResetRestoresFraming() {
        var orbit = PlatformModelCameraState(radius: 1, fieldOfView: 35, aspect: 1)
        let framed = orbit.distance
        orbit.zoom(scale: 1000)
        XCTAssertEqual(orbit.distance, orbit.minDistance, accuracy: 0.0001)
        orbit.zoom(scale: 0.0001)
        XCTAssertEqual(orbit.distance, orbit.maxDistance, accuracy: 0.0001)
        orbit.zoom(scale: .nan)
        XCTAssertEqual(orbit.distance, orbit.maxDistance, accuracy: 0.0001)
        orbit.pan(dx: 50, dy: 20, viewHeight: 200)
        XCTAssertNotEqual(orbit.target, .zero)
        orbit.rotate(dx: 30, dy: 30)
        orbit.reset()
        XCTAssertEqual(orbit.distance, framed, accuracy: 0.0001)
        XCTAssertEqual(orbit.target, .zero)
        XCTAssertEqual(orbit.yaw, PlatformModelCameraState.defaultYaw)
    }

    func testRefitKeepsZoomFactor() {
        var orbit = PlatformModelCameraState(radius: 1, fieldOfView: 35, aspect: 1)
        orbit.zoom(scale: 2)
        let factor = orbit.zoomFactor
        orbit.refit(aspect: 0.5)
        XCTAssertEqual(orbit.zoomFactor, factor, accuracy: 0.0001)
    }

    func testDegenerateRadiusFallsBack() {
        let orbit = PlatformModelCameraState(radius: 0, fieldOfView: 35, aspect: 1)
        XCTAssertEqual(orbit.radius, 1)
        XCTAssertTrue(orbit.distance.isFinite)
    }

    func testPanFollowsCameraAxesAndClampsTarget() {
        var orbit = PlatformModelCameraState(radius: 2)
        orbit.yaw = .pi / 4
        orbit.pitch = .pi / 4
        XCTAssertEqual(orbit.up.x, -0.5, accuracy: 0.0001)
        XCTAssertEqual(orbit.up.y, Float(0.5).squareRoot(), accuracy: 0.0001)
        XCTAssertEqual(orbit.up.z, -0.5, accuracy: 0.0001)

        orbit.yaw = 0
        orbit.pitch = 0
        orbit.pan(dx: 30, dy: 40, viewHeight: 200)
        XCTAssertLessThan(orbit.target.x, 0)
        XCTAssertLessThan(orbit.target.y, 0)
        XCTAssertEqual(orbit.target.z, 0, accuracy: 0.0001)
        orbit.pan(dx: 30_000, dy: 40_000, viewHeight: 200)
        XCTAssertEqual(orbit.target.x, -3.6, accuracy: 0.0001)
        XCTAssertEqual(orbit.target.y, -4.8, accuracy: 0.0001)
        XCTAssertEqual(length(orbit.target), orbit.radius * 3, accuracy: 0.0001)
    }

    private func length(_ value: SIMD3<Float>) -> Float {
        return dot(value, value).squareRoot()
    }

    private func dot(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        return lhs.x * rhs.x + lhs.y * rhs.y + lhs.z * rhs.z
    }
}
