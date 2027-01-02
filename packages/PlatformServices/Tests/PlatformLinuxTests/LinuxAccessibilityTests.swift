import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxAccessibilityTests: XCTestCase {
    private typealias Node = StandInAccessibility.Node

    private let labels = StandInAccessibility.labels

    func testReadingOrderPrependsHeader() {
        let accessibility = StandInAccessibility()
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: nil) as? [String], ["a", "b"])
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: (items: ["h"], frame: .zero)) as? [String], ["h", "a", "b"])
    }

    func testReadingOrderFollowsTheScreenInBothDirections() {
        addTeardownBlock { [previous = Platform.current] in Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        func frame(left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
            CGRect(x: left, y: 1080 - top - height, width: width, height: height)
        }
        let back = Node("back", screenFrame: frame(left: 8, top: 8, width: 40, height: 28))
        let title = Node("title", screenFrame: frame(left: 60, top: 10, width: 240, height: 24))
        let badge = Node("badge", screenFrame: frame(left: 270, top: 14, width: 20, height: 16))
        let menu = Node("menu", screenFrame: frame(left: 312, top: 8, width: 40, height: 28))
        let list = Node("list", screenFrame: frame(left: 0, top: 44, width: 360, height: 500))
        let header = (items: [menu, back] as [Any], frame: frame(left: 0, top: 0, width: 360, height: 44))
        let accessibility = StandInAccessibility()
        for (isRightToLeft, expected) in [(false, ["back", "title", "badge", "menu", "list"]), (true, ["menu", "title", "badge", "back", "list"])] {
            windows.applicationIsRightToLeft = isRightToLeft
            XCTAssertEqual(labels(accessibility.readingOrder([list, menu, badge, title, back], header: nil)), expected)
            XCTAssertEqual(labels(accessibility.readingOrder([list, badge, title], header: header)), expected)
        }
    }

    func testReadingOrderIsKeptWhenTheLayoutGivesNone() {
        let accessibility = StandInAccessibility()
        let upwards = (0..<65).map { Node("\($0)", screenFrame: CGRect(x: 0, y: CGFloat($0) * 30, width: 100, height: 20)) }
        XCTAssertEqual(labels(accessibility.readingOrder(Array(upwards.prefix(64)), header: nil)), (0..<64).reversed().map(String.init))
        XCTAssertEqual(labels(accessibility.readingOrder(upwards, header: nil)), (0..<65).map(String.init))

        let flat = Node("flat", screenFrame: CGRect(x: 0, y: 0, width: 100, height: 0.5))
        let beside = Node("beside", screenFrame: CGRect(x: 60, y: 30, width: 100, height: 20))
        XCTAssertEqual(labels(accessibility.readingOrder([upwards[0], upwards[1], flat], header: nil)), ["0", "1", "flat"])
        XCTAssertEqual(labels(accessibility.readingOrder([upwards[0], upwards[1], "text"], header: nil)), ["0", "1", "?"])
        XCTAssertEqual(labels(accessibility.readingOrder([upwards[0], beside], header: nil)), ["0", "beside"])

        let enabled = Platform.accessibilityTreeEnabled
        defer { Platform.accessibilityTreeEnabled = enabled }
        Platform.accessibilityTreeEnabled = false
        XCTAssertEqual(labels(accessibility.readingOrder([upwards[0], upwards[1]], header: nil)), ["0", "1"])
    }

    func testOnlyChildrenOnTheHeaderLineJoinItsItems() {
        let children = [
            Node("tall", screenFrame: CGRect(x: 0, y: -2.5, width: 40, height: 45)),
            Node("below", screenFrame: CGRect(x: 0, y: -11, width: 40, height: 20)),
            Node("flat", screenFrame: CGRect(x: 0, y: 20, width: 40, height: 0)),
            Node("top edge", screenFrame: CGRect(x: 200, y: 30, width: 40, height: 20)),
            Node("largest", screenFrame: CGRect(x: 10, y: -2, width: 40, height: 44)),
        ]
        let header = (items: [Node("menu", screenFrame: CGRect(x: 280, y: 10, width: 40, height: 20))] as [Any], frame: CGRect(x: 0, y: 0, width: 320, height: 40))
        let order = StandInAccessibility().readingOrder(children, header: header)
        XCTAssertEqual(labels(order), ["largest", "top edge", "menu", "tall", "below", "flat"])
    }

    func testFramesThatAreNotFiniteCountAsEmpty() {
        let accessibility = StandInAccessibility()
        let low = Node("low", screenFrame: CGRect(x: 0, y: 0, width: 40, height: 20))
        let high = Node("high", screenFrame: CGRect(x: 300, y: 40, width: 40, height: 20))
        let higher = Node("higher", screenFrame: CGRect(x: 10, y: 40, width: 40, height: 20))
        for number in [CGFloat.nan, .infinity, -.infinity] {
            let lost = Node("lost", screenFrame: CGRect(x: number, y: 50, width: 40, height: 20))
            XCTAssertEqual(labels(accessibility.readingOrder([low, higher, lost], header: nil)), ["low", "higher", "lost"])
            let line = (items: [high, lost] as [Any], frame: CGRect(x: 0, y: 40, width: 340, height: 20))
            XCTAssertEqual(labels(accessibility.readingOrder([low, higher], header: line)), ["lost", "higher", "high", "low"])
            let nowhere = (items: [high] as [Any], frame: CGRect(x: 0, y: number, width: 340, height: 20))
            XCTAssertEqual(labels(accessibility.readingOrder([low], header: nowhere)), ["high", "low"])
        }
    }

    func testAuditReportsEachUnlabeledNodeOnce() {
        let window = Node(" Chats\n")
        let photo = Node(" ", .image)
        let send = Node(nil, .button) { [photo, window, photo] }
        window.makeChildren = { [
            send, Node("Back", .button), Node(nil, .button, isElement: false), Node(nil, isElement: false) { [Node(nil, .checkBox)] },
            Node(nil, .staticText, value: "12:30"), Node(nil, .staticText, value: " "), "text",
        ] }
        let accessibility = StandInAccessibility()
        XCTAssertEqual(accessibility.audit(window), [
            "unlabeledControl: Node(Chats) > Node",
            "unlabeledImage: Node(Chats) > Node > Node",
            "unlabeledControl: Node(Chats) > Node > Node",
            "emptyText: Node(Chats) > Node",
        ])
        for role in [.button, .checkBox, .incrementor, .link, .radioButton, .slider] as [PlatformAccessibilityRole] {
            XCTAssertEqual(accessibility.audit(Node(nil, role)), ["unlabeledControl: Node"])
        }
        XCTAssertEqual(accessibility.audit(Node(nil, .busyIndicator)) + accessibility.audit(Node(nil)) + accessibility.audit(accessibility), [])
    }

    func testAuditReachesNodesMadeOnDemandAndStopsInAnEndlessTree() {
        let accessibility = StandInAccessibility()
        XCTAssertEqual(accessibility.audit(Node("list") { (0..<5).map { _ in Node("row") { [Node(nil, .button)] } } }).count, 5)
        func endless() -> Node { Node(nil, .button) { [endless()] } }
        XCTAssertEqual(accessibility.audit(endless()).count, 64)
        XCTAssertEqual(accessibility.audit(Node("list") { (0..<100_050).map { _ in Node(nil, .button) } }).count, 99_999)
    }
}
