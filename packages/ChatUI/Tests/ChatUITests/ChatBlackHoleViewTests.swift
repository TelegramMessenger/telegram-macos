import XCTest
import AppKit
@testable import ChatUI

final class ChatBlackHoleViewTests: XCTestCase {
    private let size = NSMakeSize(360, 60)

    private func makeHole() -> ChatBlackHoleView {
        let view = ChatBlackHoleView(frame: NSMakeRect(0, 0, size.width, size.height))
        view.holeCenter = NSMakePoint(10, 30)
        view.badgeRadius = 4
        view.textWidth = 240
        view.textOrigin = NSMakePoint(100, 8)
        view.subtitleOrigin = NSMakePoint(100, 28)
        view.update(text: "Compacting conversation…", subtitle: "Summarizing 16 messages · 51s", font: .systemFont(ofSize: 13, weight: .medium), subtitleFont: .systemFont(ofSize: 12), color: .black, subtitleColor: .black)
        return view
    }

    private func inkInTextArea(_ view: ChatBlackHoleView) -> Int {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        view.renderGlyphs(in: context)
        var ink = 0
        for y in 0 ..< height {
            for x in 80 ..< width where pixels[(y * width + x) * 4 + 3] > 0 {
                ink += 1
            }
        }
        return ink
    }

    func testRunningHoleDrawsTheText() {
        XCTAssertGreaterThan(inkInTextArea(makeHole()), 0)
    }

    func testRelayoutAfterTheBangStartsKeepsTheTextGone() {
        let view = makeHole()
        view.finish(headline: "", subtitle: "", font: .systemFont(ofSize: 13, weight: .medium), subtitleFont: .systemFont(ofSize: 12), color: .black, subtitleColor: .black)
        XCTAssertEqual(inkInTextArea(view), 0)
        view.textWidth = 200
        view.textOrigin = NSMakePoint(100, 10)
        view.subtitleOrigin = NSMakePoint(100, 30)
        XCTAssertEqual(inkInTextArea(view), 0)
    }

    func testPointerPullsTowardTheCursor() {
        let pull = ChatBlackHoleView.pointerPull(at: NSMakePoint(100, 100), pointer: NSMakePoint(120, 100))
        XCTAssertGreaterThan(pull.dx, 0)
        XCTAssertEqual(pull.dy, 0, accuracy: 1e-6)
    }

    func testPointerIgnoresFarLetters() {
        let pull = ChatBlackHoleView.pointerPull(at: NSMakePoint(0, 0), pointer: NSMakePoint(ChatBlackHoleView.pointerReach + 1, 0))
        XCTAssertEqual(pull.dx, 0)
        XCTAssertEqual(pull.dy, 0)
        let none = ChatBlackHoleView.pointerPull(at: NSMakePoint(0, 0), pointer: nil)
        XCTAssertEqual(none.dx, 0)
        XCTAssertEqual(none.dy, 0)
    }

    func testPointerPullFadesWithDistance() {
        let near = ChatBlackHoleView.pointerPull(at: NSMakePoint(0, 0), pointer: NSMakePoint(20, 0)).dx
        let middle = ChatBlackHoleView.pointerPull(at: NSMakePoint(0, 0), pointer: NSMakePoint(60, 0)).dx
        let edge = ChatBlackHoleView.pointerPull(at: NSMakePoint(0, 0), pointer: NSMakePoint(ChatBlackHoleView.pointerReach - 1, 0)).dx
        XCTAssertGreaterThan(near, middle)
        XCTAssertGreaterThan(middle, edge)
        XCTAssertLessThan(edge, middle * 0.01)
    }

    func testFlyingLettersStillFallInWithTheCursorOnTheText() {
        let view = makeHole()
        view.setRunning(true, animated: false)
        view.pointer = NSMakePoint(130, 14)
        var longest: CFTimeInterval = 0
        for _ in 0 ..< 8 * 120 {
            view.simulate(1.0 / 120.0)
            longest = max(longest, view.longestFlight)
        }
        XCTAssertLessThan(longest, 4)
    }

    func testStandingLettersIgnoreTheCursor() {
        let still = makeHole()
        let pulled = makeHole()
        still.setRunning(true, animated: false)
        pulled.setRunning(true, animated: false)
        pulled.pointer = NSMakePoint(200, 14)
        for _ in 0 ..< 12 {
            still.simulate(1.0 / 120.0)
            pulled.simulate(1.0 / 120.0)
        }
        XCTAssertEqual(inkInTextArea(still), inkInTextArea(pulled))
    }

    func testRestartShowsTheTextAgain() {
        let view = makeHole()
        view.finish(headline: "", subtitle: "", font: .systemFont(ofSize: 13, weight: .medium), subtitleFont: .systemFont(ofSize: 12), color: .black, subtitleColor: .black)
        view.restart()
        XCTAssertGreaterThan(inkInTextArea(view), 0)
    }
}
