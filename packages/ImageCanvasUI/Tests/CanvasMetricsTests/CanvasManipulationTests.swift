import CanvasMetrics
import Foundation
import XCTest

final class CanvasManipulationTests: XCTestCase {
    private func check(_ point: CGPoint, _ x: Double, _ y: Double, line: UInt = #line) {
        XCTAssertEqual(Double(point.x), x, accuracy: 1e-9, line: line)
        XCTAssertEqual(Double(point.y), y, accuracy: 1e-9, line: line)
    }

    private func check(_ size: CGSize, _ width: Double, _ height: Double, line: UInt = #line) {
        check(CGPoint(x: size.width, y: size.height), width, height, line: line)
    }

    private func placement(rotation: Double = 0, scale: Double = 1) -> CanvasPlacement {
        CanvasPlacement(origin: CGPoint(x: 10, y: 20), viewScale: 0.5, position: CGPoint(x: 100, y: 200), rotation: CGFloat(rotation), scale: CGFloat(scale))
    }

    func testPlacementScalesTurnsAndMovesInThatOrder() {
        check(placement().canvas(CGPoint(x: 100, y: 200)), 60, 120)
        check(placement(scale: 2).apply(CGPoint(x: 10, y: 0)), 70, 120)
        check(placement(rotation: .pi / 2, scale: 2).apply(CGPoint(x: 10, y: 0)), 60, 130)
    }

    func testEdgeHandlesKeepTheirInsetInScreenPoints() {
        for scale in [0.5, 1, 4] {
            let handles = placement(scale: scale).edgeHandles(CGSize(width: 40, height: 20), inset: 15)
            XCTAssertEqual(handles.count, 2)
            check(handles[0], 60 - 10 * scale - 15, 120)
            check(handles[1], 60 + 10 * scale + 15, 120)
        }
        check(placement(scale: 4).outline(CGSize(width: 40, height: 20), inset: 15), 110, 70)
    }

    func testResizeHandlesGoRowByRowWithoutTheCenter() {
        let handles = placement().resizeHandles(CGSize(width: 40, height: 20))
        XCTAssertEqual(handles.map(\.dx), [-1, 0, 1, -1, 1, -1, 0, 1])
        XCTAssertEqual(handles.map(\.dy), [-1, -1, -1, 0, 0, 1, 1, 1])
        check(handles[0].point, 50, 115)
        check(handles[7].point, 70, 125)
    }

    func testTailHandleStartsAtTheBottomEdge() {
        let size = CGSize(width: 40, height: 20)
        check(placement().tailHandle(size, tail: CGPoint(x: 0.25, y: 6), mirrored: false), 55, 128)
        check(placement().tailHandle(size, tail: CGPoint(x: 0.25, y: 6), mirrored: true), 65, 128)
        check(CanvasManipulation.tail(at: CGPoint(x: -10, y: 16), of: size), 0.25, 6)
        check(CanvasManipulation.tail(at: CGPoint(x: -90, y: -3), of: size), 0, 0)
        check(CanvasManipulation.tail(at: CGPoint(x: 90, y: 300), of: size), 1, 20)
        check(CanvasManipulation.tail(at: CGPoint(), of: CGSize()), 0, 0)
    }

    func testMoveSnapsEachAxisToTheMiddleOnItsOwn() {
        let canvas = CanvasViewport(size: CGSize(width: 500, height: 500), imageSize: CGSize(width: 1000, height: 1000))
        let start = CGPoint(x: 400, y: 100)
        let near = CanvasManipulation.moved(start, by: CGPoint(x: 81, y: 0), in: canvas)
        check(near.position, 500, 100)
        XCTAssertTrue(near.snapsX)
        XCTAssertFalse(near.snapsY)
        let edge = CanvasManipulation.moved(start, by: CGPoint(x: 80, y: 385), in: canvas)
        check(edge.position, 480, 500)
        XCTAssertFalse(edge.snapsX)
        XCTAssertTrue(edge.snapsY)
    }

    func testTurnScalesByDistanceAndSnapsToEighthsOfATurn() {
        let center = CGPoint(x: 50, y: 50), start = CGPoint(x: 60, y: 50)
        let snapped = CanvasManipulation.turned(scale: 1, rotation: 0, around: center, from: start, to: CGPoint(x: 50.5, y: 70))
        XCTAssertTrue(snapped.snaps)
        XCTAssertEqual(Double(snapped.rotation), .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(Double(snapped.scale), 2, accuracy: 1e-3)
        let free = CanvasManipulation.turned(scale: 1, rotation: 0.2, around: center, from: start, to: start)
        XCTAssertFalse(free.snaps)
        XCTAssertEqual(Double(free.rotation), 0.2, accuracy: 1e-9)
        XCTAssertEqual(Double(CanvasManipulation.turned(scale: 1, rotation: 0, around: center, from: start, to: center).scale), 0.05, accuracy: 1e-9)
    }

    func testResizeHoldsTheOppositeCornerInPlace() {
        let size = CGSize(width: 100, height: 60)
        for rotation in [0, 0.4, -2.1] {
            let old = CanvasPlacement(origin: CGPoint(), viewScale: 1, position: CGPoint(x: 300, y: 300), rotation: CGFloat(rotation), scale: 1.5)
            let result = CanvasManipulation.resized(size, dx: 1, dy: -1, by: CGPoint(x: 23, y: 11), scale: 1.5, rotation: CGFloat(rotation), minimum: 5, keepsAspect: false)
            var new = old
            new.position = CGPoint(x: old.position.x + result.shift.x, y: old.position.y + result.shift.y)
            let held = old.apply(CGPoint(x: -50, y: 30))
            check(new.apply(CGPoint(x: -result.size.width / 2, y: result.size.height / 2)), Double(held.x), Double(held.y))
        }
    }

    func testResizeStopsAtTheMinimumAndLeavesTheOtherSideAlone() {
        let size = CGSize(width: 100, height: 60)
        let shrunk = CanvasManipulation.resized(size, dx: 1, dy: 0, by: CGPoint(x: -500, y: 40), scale: 1, rotation: 0, minimum: 30, keepsAspect: false)
        check(shrunk.size, 30, 60)
        check(shrunk.shift, -35, 0)
        let star = CanvasManipulation.resized(size, dx: 1, dy: 1, by: CGPoint(x: 10, y: 80), scale: 1, rotation: 0, minimum: 30, keepsAspect: true)
        check(star.size, 140, 140)
        check(CanvasManipulation.resized(size, dx: 0, dy: 1, by: CGPoint(x: 10, y: 20), scale: 1, rotation: 0, minimum: 30, keepsAspect: true).size, 80, 80)
        check(CanvasManipulation.magnified(size, by: 0.4, minimum: 30), 40, 30)
        XCTAssertEqual(Double(CanvasManipulation.minimumSide(CGSize(width: 800, height: 600))), 30, accuracy: 1e-9)
    }
}
