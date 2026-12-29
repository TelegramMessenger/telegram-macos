import Foundation
import NeuralActivityMotion
import XCTest

final class ChatNeuralCloudTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120)

    private func frame(_ cloud: inout ChatNeuralCloud, from start: Double = 0, to end: Double) -> ChatNeuralFrame {
        var time = start
        while time < end {
            cloud.step(to: time, size: size)
            time += 1.0 / 60
        }
        cloud.step(to: end, size: size)
        return cloud.frame(time: end, size: size)
    }

    private func assertFinite(_ frame: ChatNeuralFrame, line: UInt = #line) {
        let values = frame.particles + frame.segments + frame.segmentInfo + frame.rings + frame.ringInfo + frame.glints + frame.glintInfo + frame.sprites + [frame.core, frame.disk, frame.mark, frame.flare]
        XCTAssertTrue(values.allSatisfy { ($0.x + $0.y + $0.z + $0.w).isFinite }, line: line)
        XCTAssertEqual(frame.segments.count, frame.segmentInfo.count, line: line)
        XCTAssertEqual(frame.rings.count, frame.ringInfo.count, line: line)
        XCTAssertEqual(frame.glints.count, frame.glintInfo.count, line: line)
    }

    func testTheSameSeedGivesTheSameFrames() {
        var first = ChatNeuralCloud(seed: 7), second = ChatNeuralCloud(seed: 7), other = ChatNeuralCloud(seed: 8)
        let a = frame(&first, to: 3), b = frame(&second, to: 3), c = frame(&other, to: 3)
        XCTAssertEqual(a.particles, b.particles)
        XCTAssertEqual(a.segments, b.segments)
        XCTAssertNotEqual(a.segments, c.segments)
        assertFinite(a)
    }

    func testAnIdleCloudStaysInsideItsView() {
        var cloud = ChatNeuralCloud(seed: 1)
        let frame = frame(&cloud, to: 5)
        XCTAssertFalse(frame.particles.isEmpty)
        XCTAssertTrue(frame.particles.allSatisfy { $0.x > 0 && $0.x < 200 && $0.y > 0 && $0.y < 120 })
        XCTAssertEqual(frame.core.x, 100)
        XCTAssertEqual(frame.core.y, 60)
    }

    func testAMorphStartsOnce() {
        var cloud = ChatNeuralCloud(seed: 5)
        XCTAssertEqual(frame(&cloud, to: 1).disk, .zero)
        cloud.beginMorph(at: 1, radius: 22)
        cloud.beginMorph(at: 1.5, radius: 50)
        let end = frame(&cloud, from: 1, to: 1 + ChatNeuralCloud.morphDuration)
        assertFinite(end)
        XCTAssertGreaterThan(end.disk.w, 0.99)
        XCTAssertLessThan(end.disk.z, 50)
    }

    func testAPauseDoesNotBreakTheSimulation() {
        var cloud = ChatNeuralCloud(seed: 9)
        _ = frame(&cloud, to: 1)
        cloud.step(to: 5000, size: size)
        assertFinite(cloud.frame(time: 5000, size: size))
    }
}
