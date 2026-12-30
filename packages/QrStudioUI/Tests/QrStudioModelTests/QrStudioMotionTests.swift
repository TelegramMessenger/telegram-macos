import QrStudioModel
import XCTest

final class QrStudioMotionTests: XCTestCase {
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
}
