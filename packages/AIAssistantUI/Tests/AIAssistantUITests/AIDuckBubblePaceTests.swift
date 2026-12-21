import XCTest
import CoreGraphics
@testable import AIAssistantUI

final class AIDuckBubblePaceTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1512, height: 945)
    private let middle = CGPoint(x: 700, y: 400)

    private func settled(_ members: [Int64] = [1, 2, 3], seconds: Double = 2) -> AIDuckBubblePhysics {
        var physics = AIDuckBubblePhysics(duckCenter: middle, duckRadius: 26, members: members, bounds: bounds)
        advance(&physics, seconds: seconds)
        return physics
    }

    private func advance(_ physics: inout AIDuckBubblePhysics, seconds: Double, fps: Double = 120) {
        for _ in 0 ..< Int(seconds * fps) {
            physics.advance(1 / fps)
        }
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

    func testIdleOrbitIsCalm() {
        let physics = settled()
        XCTAssertTrue(physics.isCalm)
    }

    func testBusyCoreIsNotCalmUntilItFades() {
        var physics = settled()
        physics.busy = true
        XCTAssertFalse(physics.isCalm)
        advance(&physics, seconds: 2)
        XCTAssertFalse(physics.isCalm)
        physics.busy = false
        advance(&physics, seconds: 0.5)
        XCTAssertFalse(physics.isCalm)
        advance(&physics, seconds: 3)
        XCTAssertTrue(physics.isCalm)
    }

    func testJoiningAndLeavingMembersAreNotCalm() {
        var physics = settled()
        physics.setMembers([1, 2, 3, 4])
        XCTAssertFalse(physics.isCalm)
        advance(&physics, seconds: 3)
        XCTAssertTrue(physics.isCalm)
        physics.setMembers([1, 2])
        XCTAssertFalse(physics.isCalm)
        advance(&physics, seconds: 3)
        XCTAssertTrue(physics.isCalm)
    }

    func testMovingDuckIsNotCalm() {
        var physics = settled()
        for step in 1 ... 30 {
            physics.duckCenter = CGPoint(x: middle.x - CGFloat(step) * 3, y: middle.y)
            physics.advance(1.0 / 120)
            XCTAssertFalse(physics.isCalm)
        }
        physics.advance(1.0 / 120)
        XCTAssertFalse(physics.isCalm)
        advance(&physics, seconds: 3)
        XCTAssertTrue(physics.isCalm)
    }

    func testReducedRateShowsTheSameSimulation() {
        var full = settled()
        var slow = full
        var compared = 0
        for frame in 1 ... 1200 {
            full.advance(1.0 / 120)
            if frame % 3 == 0 {
                slow.advance(3.0 / 120)
                guard abs(full.time - slow.time) < 1e-9 else {
                    continue
                }
                compared += 1
                for (a, b) in zip(full.nodes, slow.nodes) {
                    XCTAssertEqual(a.position.x, b.position.x, accuracy: 1e-6)
                    XCTAssertEqual(a.position.y, b.position.y, accuracy: 1e-6)
                }
                for (a, b) in zip(full.avatarScreenPositions, slow.avatarScreenPositions) {
                    XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
                    XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
                }
            }
        }
        XCTAssertGreaterThan(compared, 300)
    }

    func testRendererIsCalmOnlyWithoutMorphOrFlights() {
        let renderer = AIDuckChatBubbleRenderer()
        XCTAssertFalse(renderer.isCalm)
        renderer.configure(members: [1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 {
            renderer.advance(1.0 / 120)
        }
        XCTAssertTrue(renderer.isCalm)
        renderer.morphMembrane(opening: true, capsule: { CGRect(x: 600, y: 600, width: 80, height: 30) }, fallback: CGRect(x: 600, y: 600, width: 80, height: 30), duration: 0.4, now: 0)
        XCTAssertFalse(renderer.isCalm)
        let restingLayers = renderer.front.sublayers?.count ?? 0
        renderer.popMembrane()
        XCTAssertEqual(renderer.front.sublayers?.suffix(9).map { $0.bounds.width }, [3, 2, 2, 3, 2, 2, 3, 2, 2])
        XCTAssertEqual(renderer.front.sublayers?.count, restingLayers + 9)
        renderer.clearFlights()
        XCTAssertEqual(renderer.front.sublayers?.count, restingLayers)
        XCTAssertTrue(renderer.isCalm)
        renderer.fly(1, from: CGRect(x: 0, y: 0, width: 26, height: 26), to: { CGRect(x: 10, y: 10, width: 26, height: 26) }, fallback: .zero, duration: 0.3, delay: 0, holds: true, now: 0, completion: nil)
        XCTAssertFalse(renderer.isCalm)
    }

    func testEqualLengthDuckExitsContinueInTheCurrentDirection() {
        let clip = AIDuckPose.laptop.key(.blue)
        let layout = AIDuckClipLayout.of(clip)
        let advancing = AIDuckPosition(clip: clip, index: layout.loopForward.lowerBound + 94)
        let reversing = AIDuckPosition(clip: clip, index: layout.loopBackward.lowerBound + 84)
        XCTAssertEqual(AIDuckPlanner.exit(advancing).last?.range, layout.outro)
        XCTAssertEqual(AIDuckPlanner.exit(reversing).last?.range, layout.introBackward)
    }

    func testAvatarSyncSkipsTransactionWhenNothingChanges() {
        let renderer = AIDuckChatBubbleRenderer()
        renderer.configure(members: [1, 2, 3], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 1)
        for _ in 0 ..< 240 {
            renderer.advance(1.0 / 120)
        }
        XCTAssertEqual(renderer.avatarTransactions, 1)
        renderer.configure(members: [3, 1, 2], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 2)
        renderer.configure(members: [3, 1, 2, 4], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 3)
        renderer.configure(members: [3, 4], duckCenter: middle, duckRadius: 26, bounds: bounds, busy: false)
        XCTAssertEqual(renderer.avatarTransactions, 4)
        for _ in 0 ..< 240 {
            renderer.advance(1.0 / 120)
        }
        XCTAssertEqual(renderer.avatarTransactions, 5)
        XCTAssertEqual(renderer.members, [3, 4])
    }
}
