@testable import ClientApp
import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class ClientSwipeDragTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)
    private let center = CGPoint(x: 150, y: 100)
    private var events: [[Value]] = []

    private func screen(_ source: String, rtl: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rtl)
        screen.clock.uptime = { 0 }
        screen.emitted = { [weak self] name, args in
            guard name == "drag" else { return false }
            self?.events.append(args)
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private let pages = """
    ScrollView {
        Rect().frame(height: 800).fillWidth()
    }.fillWidth().fillHeight().onSwipeDrag(leading: true, trailing: true) {
        emit("drag", phase, translation, progress, velocity)
    }
    """

    func testEmbeddedPageAccumulatesAHorizontalSwipeAndEndsOnce() throws {
        let reader = try screen(pages)
        let window = try screen("Media(\"screen:reader\").fillWidth().fillHeight()")
        window.embedded = { $0 == "screen:reader" ? reader : nil }
        window.frame(size, scale: 1, time: 0)
        window.scroll(center, dx: -30, dy: -2, precise: true)
        window.frame(size, scale: 1, time: 0.05)
        window.scroll(center, dx: -45, dy: 1, precise: true)
        window.frame(size, scale: 1, time: 0.12)
        XCTAssertEqual(events.compactMap { $0.first?.asString }, ["began", "changed", "changed"])
        window.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(events.compactMap { $0.first?.asString }, ["began", "changed", "changed", "ended"])
        XCTAssertEqual(events.last, ["ended", .double(-75), .double(-0.25), .double(-1500)])
        XCTAssertEqual(reader.scroller?.scrollOffset.y, 0)
    }

    func testVerticalScrollingAndHorizontalWheelDoNotSwitchPages() throws {
        let reader = try screen(pages)
        reader.scroll(center, dx: 2, dy: -40, precise: true)
        reader.scroll(center, dx: 25, dy: -4, precise: true)
        XCTAssertEqual(reader.scroller?.scrollOffset.y, 44)
        reader.scroll(center, dx: 80, dy: 0, precise: false)
        XCTAssertTrue(events.isEmpty)
    }

    func testDragRespectsTheEdgeAndReadingDirectionAndCancelsOnExit() throws {
        let reader = try screen("""
        Rect().fillWidth().fillHeight().onSwipeDrag(leading: true, edge: 20) { emit("drag", phase, translation) }
        """, rtl: true)
        let edge = CGPoint(x: 290, y: 80)
        reader.scroll(center, dx: -45, dy: 0, precise: true)
        reader.scroll(edge, dx: 45, dy: 0, precise: true)
        XCTAssertTrue(events.isEmpty)
        reader.scroll(edge, dx: -45, dy: 0, precise: true)
        reader.exit()
        reader.frame(size, scale: 1, time: 1)
        XCTAssertEqual(events, [["began", .double(0)], ["changed", .double(45)], ["cancelled", .double(45)]])
    }

    func testHorizontalContentKeepsItsOwnScrollEvenAtTheEdge() throws {
        let reader = try screen("""
        ScrollView(.horizontal) {
            Rect().frame(width: 800, height: 200)
        }.fillWidth().fillHeight().onSwipeDrag(leading: true, trailing: true) { emit("drag", phase) }
        """)
        reader.scroll(center, dx: 100, dy: 0, precise: true)
        reader.scroll(center, dx: -80, dy: 0, precise: true)
        let strip = try XCTUnwrap(reader.hit(center) { $0.kind == .hscroll }?.element)
        XCTAssertEqual(strip.scrollOffset.x, 80)
        XCTAssertTrue(events.isEmpty)
    }
}
