import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class WindowsAccessibilityTests: XCTestCase {
    private typealias Node = StandInAccessibility.Node

    private let labels = StandInAccessibility.labels

    func testReadingOrderFollowsTheWindowInBothDirections() {
        let previous = Platform.current
        let application = HeadlessWindows()
        Platform.install(Platform.headless(windows: application))
        defer { Platform.install(previous) }
        func frame(left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) -> CGRect {
            PlatformScreen.logicalFrame(left: left, bottom: bottom, width: right - left, height: bottom - top, topY: 1080, scale: 1.5)
        }
        let back = Node("back", screenFrame: frame(left: 11, top: 13, right: 71, bottom: 55))
        let title = Node("title", screenFrame: frame(left: 91, top: 16, right: 451, bottom: 52))
        let badge = Node("badge", screenFrame: frame(left: 405, top: 22, right: 435, bottom: 46))
        let menu = Node("menu", screenFrame: frame(left: 469, top: 13, right: 529, bottom: 55))
        let list = Node("list", screenFrame: frame(left: 0, top: 67, right: 541, bottom: 818))
        let header = (items: [menu, back] as [Any], frame: frame(left: 0, top: 0, right: 541, bottom: 67))
        let accessibility = StandInAccessibility()
        for (isRightToLeft, expected) in [(false, ["back", "title", "badge", "menu", "list"]), (true, ["menu", "title", "badge", "back", "list"])] {
            application.applicationIsRightToLeft = isRightToLeft
            XCTAssertEqual(labels(accessibility.readingOrder([list, menu, badge, title, back], header: nil)), expected)
            XCTAssertEqual(labels(accessibility.readingOrder([list, badge, title], header: header)), expected)
        }
    }
}
