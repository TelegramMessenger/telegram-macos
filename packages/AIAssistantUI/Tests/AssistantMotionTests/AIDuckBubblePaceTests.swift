import Foundation
import XCTest
@testable import AssistantMotion

final class AIDuckBubblePaceTests: XCTestCase {
    private func bubble() -> AIDuckBubblePhysics {
        AIDuckBubblePhysics(duckCenter: CGPoint(x: 700, y: 400), duckRadius: 26, members: [-1, 2, 3],
                            bounds: CGRect(x: 0, y: 0, width: 1512, height: 945))
    }

    func testSelectsRateFromCalmAndActivity() {
        XCTAssertEqual(AIDuckBubblePace.select(calm: false, active: true), .full)
        XCTAssertEqual(AIDuckBubblePace.select(calm: false, active: false), .full)
        XCTAssertEqual(AIDuckBubblePace.select(calm: true, active: true), .calm)
        XCTAssertEqual(AIDuckBubblePace.select(calm: true, active: false), .paused)
    }

    func testIntervalsAreWholeVsyncMultiples() {
        XCTAssertEqual(AIDuckBubblePace.interval(.full, displayRate: 120)!, 1.0 / 120, accuracy: 1e-12)
        XCTAssertEqual(AIDuckBubblePace.interval(.calm, displayRate: 120)!, 3.0 / 120, accuracy: 1e-12)
        XCTAssertEqual(AIDuckBubblePace.interval(.full, displayRate: 60)!, 1.0 / 60, accuracy: 1e-12)
        XCTAssertEqual(AIDuckBubblePace.interval(.calm, displayRate: 60)!, 2.0 / 60, accuracy: 1e-12)
        XCTAssertNil(AIDuckBubblePace.interval(.paused, displayRate: 120))
        XCTAssertEqual(AIDuckBubblePace.divisor(displayRate: 120), 3)
        XCTAssertEqual(AIDuckBubblePace.divisor(displayRate: 60), 2)
        XCTAssertEqual(AIDuckBubblePace.displayRate(nil), 60)
        XCTAssertEqual(AIDuckBubblePace.displayRate(144), 120)
        XCTAssertEqual(AIDuckBubblePace.displayRate(30), 60)
    }

    func testPacerSlowsDownOnlyAfterCalmSettles() {
        var pacer = AIDuckBubblePacer()
        XCTAssertEqual(pacer.pace, .full)
        XCTAssertNil(pacer.update(calm: true, active: true, now: 10))
        XCTAssertNil(pacer.update(calm: true, active: true, now: 10 + AIDuckBubblePace.settle / 2))
        XCTAssertEqual(pacer.update(calm: true, active: true, now: 10 + AIDuckBubblePace.settle), .calm)
        XCTAssertNil(pacer.update(calm: true, active: true, now: 11))
    }

    func testPacerReturnsToFullRateAtOnce() {
        var pacer = AIDuckBubblePacer()
        _ = pacer.update(calm: true, active: true, now: 0)
        XCTAssertEqual(pacer.update(calm: true, active: true, now: 1), .calm)
        XCTAssertEqual(pacer.update(calm: false, active: true, now: 1.01), .full)
        XCTAssertNil(pacer.update(calm: true, active: true, now: 1.02))
        XCTAssertEqual(pacer.update(calm: true, active: false, now: 1.02 + AIDuckBubblePace.settle), .paused)
        XCTAssertEqual(pacer.update(calm: false, active: false, now: 2), .full)
    }

    func testPacerFollowsActivationWhileCalm() {
        var pacer = AIDuckBubblePacer()
        _ = pacer.update(calm: true, active: true, now: 0)
        XCTAssertEqual(pacer.update(calm: true, active: true, now: 1), .calm)
        XCTAssertEqual(pacer.update(calm: true, active: false, now: 1.1), .paused)
        XCTAssertEqual(pacer.update(calm: true, active: true, now: 1.2), .calm)
        XCTAssertTrue(pacer.wake())
        XCTAssertEqual(pacer.pace, .full)
        XCTAssertFalse(pacer.wake())
    }

    // The full simulation cases live in rust/assistant-motion/tests/motion.rs.
    // Keep the Swift hand-over checks, including independent Rust objects after copying.
    func testBubbleBridgeDecodesTheSnapshot() throws {
        var physics = bubble()
        XCTAssertEqual(physics.members, [-1, 2, 3])
        XCTAssertEqual(physics.nodes.count, 40)
        XCTAssertEqual(physics.avatarScreenPositions.count, 3)
        XCTAssertEqual(physics.projected.x, 653.5, accuracy: 1e-6)
        XCTAssertEqual(physics.projected.y, 400, accuracy: 1e-6)
        XCTAssertEqual(physics.nodes[0].position.x, 668, accuracy: 1e-6)
        XCTAssertEqual(physics.nodes[10].position.y, 414.5, accuracy: 1e-6)
        let first = try XCTUnwrap(physics.avatars.first)
        XCTAssertEqual(first.position.x, 6.178406, accuracy: 1e-6)
        XCTAssertEqual(first.position.y, 4.226875, accuracy: 1e-6)
        let screen = try XCTUnwrap(physics.avatarScreenPositions.first)
        XCTAssertEqual(screen.x, 659.678406, accuracy: 1e-6)
        XCTAssertEqual(screen.y, 404.226875, accuracy: 1e-6)
        XCTAssertTrue(physics.front)
        XCTAssertTrue(physics.isCalm)
        physics.busy = true
        XCTAssertFalse(physics.isCalm)
        physics.busy = false
        XCTAssertTrue(physics.isCalm)
        physics.setMembers([-1, 2, 4])
        XCTAssertEqual(physics.members, [-1, 2, 4])
        let joining = try XCTUnwrap(physics.avatars.first { $0.id == 4 })
        XCTAssertEqual(joining.velocity.dx, -12.858594, accuracy: 1e-6)
        XCTAssertEqual(joining.velocity.dy, -27.104549, accuracy: 1e-6)
        XCTAssertTrue(try XCTUnwrap(physics.avatars.first { $0.id == 3 }).leaving)
        XCTAssertEqual(physics.avatarScreenPositions.count, 4)
        XCTAssertFalse(physics.isCalm)
    }

    func testBubbleBridgeCopiesKeepTheirOwnSimulation() {
        var full = bubble()
        var slow = full
        for _ in 0 ..< 3 { full.advance(1.0 / 120) }
        slow.advance(3.0 / 120)
        XCTAssertEqual(full.time, 3.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(slow.time, full.time, accuracy: 1e-9)
        let fullPoints = full.nodes.map(\.position) + full.avatarScreenPositions
        let slowPoints = slow.nodes.map(\.position) + slow.avatarScreenPositions
        XCTAssertEqual(fullPoints.count, 43)
        XCTAssertEqual(fullPoints.count, slowPoints.count)
        for (a, b) in zip(fullPoints, slowPoints) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
        }

        // setMembers must also detach shared storage before changing the Rust object.
        var edited = full
        edited.setMembers([-1, 2, 4])
        full.advance(1.0 / 120)
        XCTAssertEqual(full.members, [-1, 2, 3])
        XCTAssertEqual(edited.members, [-1, 2, 4])
    }

    func testEqualLengthDuckExitsContinueInTheCurrentDirection() {
        let clip = AIDuckPose.laptop.key(.blue)
        let layout = AIDuckClipLayout.of(clip)
        let advancing = AIDuckPosition(clip: clip, index: layout.loopForward.lowerBound + 94)
        let reversing = AIDuckPosition(clip: clip, index: layout.loopBackward.lowerBound + 84)
        XCTAssertEqual(AIDuckPlanner.exit(advancing).last?.range, layout.outro)
        XCTAssertEqual(AIDuckPlanner.exit(reversing).last?.range, layout.introBackward)
    }
}
