import Foundation
import QrStudioModel
import XCTest

final class QrStudioMotionTests: XCTestCase {
    func testGlideAsymptote() {
        let pan = QrStudioPan()
        pan.begin(at: 0)
        pan.update(translation: CGSize(width: 10, height: 0))
        pan.end(translation: CGSize(width: 10, height: 0), velocity: CGSize(width: 1000, height: 0), at: 1)
        XCTAssertEqual(pan.offset(at: 1).width, 10, accuracy: 0.001)
        XCTAssertEqual(pan.offset(at: 20).width, 10 + 1000 * 0.35, accuracy: 0.01)
    }

    func testVelocityIsClamped() {
        let pan = QrStudioPan()
        pan.begin(at: 0)
        pan.end(translation: .zero, velocity: CGSize(width: 99999, height: -99999), at: 0)
        XCTAssertEqual(pan.offset(at: 20).width, 2600 * 0.35, accuracy: 0.01)
        XCTAssertEqual(pan.offset(at: 20).height, -2600 * 0.35, accuracy: 0.01)
    }

    func testCatchDuringGlideIsContinuous() {
        let pan = QrStudioPan()
        pan.begin(at: 0)
        pan.end(translation: CGSize(width: 0, height: 50), velocity: CGSize(width: 0, height: 800), at: 0)
        let before = pan.offset(at: 0.2)
        pan.begin(at: 0.2)
        XCTAssertEqual(pan.offset(at: 0.2).height, before.height, accuracy: 0.001)
        pan.update(translation: CGSize(width: 0, height: 5))
        XCTAssertEqual(pan.offset(at: 0.3).height, before.height + 5, accuracy: 0.001)
    }

    func testActivityEndsAfterSettle() {
        let pan = QrStudioPan()
        XCTAssertFalse(pan.isActive(at: 0))
        pan.begin(at: 0)
        XCTAssertTrue(pan.isActive(at: 5))
        pan.end(translation: .zero, velocity: .zero, at: 5)
        XCTAssertTrue(pan.isActive(at: 6.5))
        XCTAssertFalse(pan.isActive(at: 6.7))
    }

    func testEdgeSqueeze() {
        let squeeze = QrStudioEdgeSqueeze(size: CGSize(width: 400, height: 800))
        let inside = squeeze.apply(CGPoint(x: 200, y: 400))
        XCTAssertEqual(inside.point, CGPoint(x: 200, y: 400))
        XCTAssertEqual(inside.scale, 1)
        var previous: CGFloat = -1
        for x in stride(from: CGFloat(-200), through: 90, by: 10) {
            let result = squeeze.apply(CGPoint(x: x, y: 400))
            XCTAssertGreaterThan(result.point.x, 0)
            XCTAssertGreaterThan(result.point.x, previous)
            previous = result.point.x
        }
        XCTAssertEqual(squeeze.alpha(0.08), 0)
        XCTAssertEqual(squeeze.alpha(0.25), 1)
    }

    func testEntranceFollowsFront() {
        let center = CGPoint.zero
        let point = CGPoint(x: 620, y: 0)
        XCTAssertEqual(QrStudioReveal.entrance(point, center: center, since: 0.99), 0)
        XCTAssertGreaterThan(QrStudioReveal.entrance(point, center: center, since: 1.3), 0.5)
        XCTAssertEqual(QrStudioReveal.entrance(point, center: center, since: 1.45), 1)
    }

    func testLatticeHashIsStableAndCoversScreen() {
        XCTAssertEqual(QrStudioLattice.hash(3, -7), QrStudioLattice.hash(3, -7))
        XCTAssertNotEqual(QrStudioLattice.hash(3, -7), QrStudioLattice.hash(-7, 3))
        let lattice = QrStudioLattice(dx: 86, dy: 70, velocity: SIMD2(-3.5, -5.5), lag: 0.04 ... 0.26, orbit: 3 ... 10)
        let cells = lattice.cells(in: CGSize(width: 400, height: 800), at: 12, offset: .zero, margin: 117, drift: QrStudioDrift(), tilt: .zero)
        XCTAssertGreaterThan(cells.count, 60)
        XCTAssertEqual(Set(cells.map { "\($0.r):\($0.c)" }).count, cells.count)
    }

    func testNeighboursDifferWithThreeOrMoreEmoji() {
        for count in 3 ... 6 {
            for r in -6 ... 6 {
                for c in -6 ... 6 {
                    let here = qrStudioEmojiIndex(r: r, c: c, count: count)
                    let shift = (r & 1) == 0 ? -1 : 0
                    let neighbours = [(r, c - 1), (r, c + 1), (r - 1, c + shift), (r - 1, c + shift + 1), (r + 1, c + shift), (r + 1, c + shift + 1)]
                    for (nr, nc) in neighbours {
                        XCTAssertNotEqual(here, qrStudioEmojiIndex(r: nr, c: nc, count: count), "count \(count) at \(r),\(c)")
                    }
                }
            }
        }
    }

    func testSingleEmojiFillsEveryNode() {
        for r in -3 ... 3 {
            for c in -3 ... 3 {
                XCTAssertEqual(qrStudioEmojiIndex(r: r, c: c, count: 1), 0)
            }
        }
    }

    func testPhaseGroupRange() {
        XCTAssertEqual(qrStudioPhaseGroup(hash: 0), 0)
        XCTAssertEqual(qrStudioPhaseGroup(hash: 0.9999), 5)
        XCTAssertEqual(qrStudioPhaseGroup(hash: 1), 5)
    }

    func testMeshCornersAreFixedAndInnerPointsStayInside() {
        for t in stride(from: 0.0, to: 200.0, by: 3.7) {
            let points = QrStudioMesh.points(at: t, pull: SIMD2(5, -5))
            XCTAssertEqual(points.count, 9)
            XCTAssertEqual(points[0], SIMD2<Float>(0, 0))
            XCTAssertEqual(points[8], SIMD2<Float>(1, 1))
            XCTAssertTrue((0.08 ... 0.92).contains(points[4].x))
            XCTAssertTrue((0.08 ... 0.92).contains(points[4].y))
        }
    }

    func testStackKeepsLayersUntilTopRevealCompletes() {
        var stack = QrStudioStageStack<String>()
        let a = stack.push("a")
        let b = stack.push("b")
        let c = stack.push("c")
        XCTAssertEqual(stack.revealCompleted(id: b), ["a"])
        XCTAssertEqual(stack.layers.map { $0.item }, ["b", "c"])
        XCTAssertEqual(stack.revealCompleted(id: c), ["b"])
        XCTAssertEqual(stack.layers.map { $0.item }, ["c"])
        XCTAssertEqual(stack.revealCompleted(id: a), [])
    }

    func testNewestRevealRetiresOlderLayersOnlyOnce() {
        var stack = QrStudioStageStack<String>()
        let first = stack.push("a")
        let second = stack.push("b")
        let third = stack.push("c")
        XCTAssertEqual(stack.revealCompleted(id: third), ["a", "b"])
        XCTAssertEqual(stack.revealCompleted(id: second), [])
        XCTAssertEqual(stack.revealCompleted(id: first), [])
        XCTAssertEqual(stack.revealCompleted(id: third), [])
        XCTAssertEqual(stack.layers.map { $0.item }, ["c"])
    }

    func testStretchIsContinuousWhenCaughtDuringSpringBack() {
        let pan = QrStudioPan()
        pan.begin(at: 0)
        pan.update(translation: CGSize(width: 150, height: 0))
        pan.end(translation: CGSize(width: 150, height: 0), velocity: .zero, at: 0)
        let before = pan.stretch(at: 0.1)
        XCTAssertGreaterThan(before.width, 30)
        pan.begin(at: 0.1)
        XCTAssertEqual(pan.stretch(at: 0.1).width, before.width, accuracy: 0.001)
        pan.update(translation: CGSize(width: 10, height: 0))
        XCTAssertEqual(pan.stretch(at: 0.1).width, before.width + 10, accuracy: 0.001)
    }

    func testDriftAndBurnGeometry() {
        let drift = QrStudioDrift()
        let p0 = drift.path(at: 0)
        let p1 = drift.path(at: 1)
        XCTAssertGreaterThan(hypot(p1.x - p0.x, p1.y - p0.y), 0.5)
        drift.record(0, SIMD2(0, 0), SIMD2(0, 0))
        drift.record(0.4, SIMD2(2, 4), SIMD2(10, 20))
        let mid = drift.sample(at: 0.2)
        XCTAssertEqual(mid.w.x, 1, accuracy: 0.001)
        XCTAssertEqual(mid.flow.y, 10, accuracy: 0.001)

        let rect = CGRect(x: 0, y: 0, width: 160, height: 24)
        XCTAssertTrue(QrStudioBurn.cutOutline(front: 0, rect: rect, time: 1, liquid: 0).isEmpty)
        XCTAssertEqual(QrStudioBurn.cutOutline(front: 80, rect: rect, time: 1, liquid: 0.5).count, 29)
        XCTAssertEqual(QrStudioBurn.cutOutline(front: 200, rect: rect, time: 1, liquid: 0).count, 4)
        XCTAssertEqual(QrStudioBurn.capsuleLeft(12, height: 24), 0, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.capsuleRight(12, pill: CGSize(width: 100, height: 24)), 100, accuracy: 0.001)
    }
}
