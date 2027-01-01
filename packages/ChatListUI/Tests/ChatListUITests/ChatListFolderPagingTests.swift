import InputDataUI
import LoomUI
import PlatformServices
import ThemeTestSupport
import XCTest

final class ChatListFolderPagingTests: XCTestCase {
    func testAnotherSwipeCanStartDuringThePreviousSpring() {
        let size = CGSize(width: 360, height: 280)
        let window = TestWindow.make(size, titled: true)
        defer { window.close() }

        let pages = (0..<4).map { _ in
            let page = LoomPlatformView(frame: CGRect(origin: .zero, size: size))
            #if canImport(AppKit)
            page.wantsLayer = true
            #endif
            return page
        }
        let section = LoomSections(frame: CGRect(origin: .zero, size: size), pages: pages)
        window.show(section.view)
        window.mouse(.mouseMoved, at: CGPoint(x: size.width / 2, y: size.height / 2))
        section.canPage = { _ in true }
        var selections: [Int] = []
        section.onSelect = { selections.append($0) }
        var position: CGFloat = 0
        section.onPosition = { value, _ in position = value }

        var time = PlatformClock.now
        func scroll(_ delta: CGFloat, phase: PlatformScrollPhase) {
            time += 0.02
            XCTAssertTrue(section.handleScrollEvent(TestWheel.event(x: LoomPlatformView.isScrollInverted ? delta : -delta, phase: phase, timestamp: time)))
        }

        scroll(-20, phase: .began)
        scroll(-60, phase: .active)
        XCTAssertEqual(pages[0].frame.minX, -80)
        XCTAssertEqual(pages[1].frame.minX, section.bounds.width - 80)
        XCTAssertGreaterThan(position, 0)
        XCTAssertLessThan(position, 1)
        scroll(0, phase: .cancelled)
        XCTAssertEqual(section.selectedIndex, 0)
        XCTAssertTrue(selections.isEmpty)

        scroll(-100, phase: .began)
        scroll(-120, phase: .active)
        scroll(0, phase: .ended)
        XCTAssertEqual(selections, [1])
        #if canImport(AppKit)
        XCTAssertNotNil(pages[1].layer?.animation(forKey: "position"))
        #else
        XCTAssertNotEqual(pages[1].shownFrame.minX, pages[1].frame.minX)
        #endif

        scroll(-100, phase: .began)
        scroll(-450, phase: .active)
        scroll(0, phase: .ended)
        XCTAssertEqual(section.selectedIndex, 2)
        XCTAssertEqual(selections, [1, 2])
    }
}
