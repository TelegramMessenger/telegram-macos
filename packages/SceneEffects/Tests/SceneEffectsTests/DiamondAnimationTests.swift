import Foundation
import XCTest
@testable import SceneEffects

final class DiamondAnimationTests: XCTestCase {
    func testDiamondTargetsRoundUpAndIncludeTheCompositeBorderInTheBudget() throws {
        func target(_ width: Double, _ height: Double) -> EffectPixelSize? {
            EffectPixelSize(width, height, scale: 2, rounding: .up, inset: 2)
        }
        let size = try XCTUnwrap(target(100.1, 50.5))
        XCTAssertEqual(size.width, 201)
        XCTAssertEqual(size.height, 101)
        XCTAssertNotNil(target(2046, 2046))
        XCTAssertNil(target(2046.1, 2046))
        XCTAssertNil(target(4094.1, 1))
        for value in [Double.nan, .infinity, .greatestFiniteMagnitude, 0, -1] {
            XCTAssertNil(target(value, 1))
            XCTAssertNil(target(1, value))
        }
    }

    private func placement(yaw: Float, speed: Float = 0, triggered: Bool = false) -> DiamondSparkleAnimation.MainPlacement {
        let pitch = DiamondMotion.referencePitch
        let x = SIMD4<Float>(cos(yaw), sin(pitch) * sin(yaw), -cos(pitch) * sin(yaw), 0)
        let z = SIMD4<Float>(sin(yaw), -sin(pitch) * cos(yaw), cos(pitch) * cos(yaw), 0)
        return DiamondSparkleAnimation.mainPlacement(xAxis: x, zAxis: z, angularSpeed: speed, rotationTriggered: triggered)
    }

    func testSparkleTracksEachFaceAndFadesWithAngleAndSpeed() {
        for face in 0..<4 {
            let angle = Float(face) * .pi / 2
            let front = placement(yaw: -angle)
            XCTAssertEqual(front.faceRotation, angle, accuracy: 0.00001)
            XCTAssertEqual(front.visibility, 1, accuracy: 0.0001)
            XCTAssertEqual(placement(yaw: -angle + .pi / 30).visibility, 0.5, accuracy: 0.0001)
            XCTAssertEqual(placement(yaw: -angle - .pi / 12).visibility, 0)
        }
        for speed: Float in [-10, 10] {
            XCTAssertEqual(placement(yaw: 0, speed: speed).visibility, 0)
            XCTAssertEqual(placement(yaw: .pi / 6, speed: speed, triggered: true).visibility, 1)
        }
    }

    func testLightsAndStreaksBetweenKeyframes() {
        let time: Float = 19.5 / 60
        let light = DiamondLightAnimation.state(time: time)
        XCTAssertEqual(light.crown.x, -20.9, accuracy: 0.003)
        XCTAssertEqual(light.crown.w, -83.55, accuracy: 0.003)
        XCTAssertEqual(light.pavilion.z, 57.7, accuracy: 0.003)
        let left = DiamondReferenceHighlights.streaks(at: time)[1]
        XCTAssertEqual(left.center.x, 185.33646, accuracy: 0.001)
        XCTAssertEqual(left.center.y, 313.13054, accuracy: 0.001)
        XCTAssertEqual(DiamondLightAnimation.state(time: 6).crownSweep, DiamondLightAnimation.state(time: 0).crownSweep)
    }

    func testRotationPulseRisesThenResetsWithReducedMotion() {
        var pulse = DiamondSparkleAnimation.RotationPulse()
        pulse.advance(rotation: 0, dt: 0.04)
        let peak = DiamondSparkleAnimation.state(time: 0)
        XCTAssertEqual(pulse.state.shape, peak.shape * 0.5)
        pulse.advance(rotation: 0, dt: 0.04)
        XCTAssertEqual(pulse.state.shape, peak.shape)
        var motion = DiamondMotion()
        motion.mainSparkleOnRotation = true
        motion.step(dt: 0.04, speed: 0, reduceMotion: false)
        XCTAssertGreaterThan(motion.rotationSparkle.state.shape.x, 0)
        motion.step(dt: 0.04, speed: 0, reduceMotion: true)
        XCTAssertEqual(motion.rotationSparkle.state.shape, .zero)
    }
}
