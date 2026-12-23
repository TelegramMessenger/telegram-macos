import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxAccessibilityTests: XCTestCase {
    private final class Source: LinuxAccessibilitySource {
        var state: LinuxAccessibilityState
        var beforeObserving: (() -> Void)?
        private var handlers: [() -> Void] = []
        var announcements: [String] = []
        var cancelled = 0

        init(_ state: LinuxAccessibilityState = LinuxAccessibilityState()) {
            self.state = state
        }

        func currentState() -> LinuxAccessibilityState {
            state
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            beforeObserving?()
            handlers.append(handler)
            return PlatformBlockObservation { [weak self] in
                self?.cancelled += 1
            }
        }

        func announce(_ text: String) {
            announcements.append(text)
        }

        func emitChange() {
            handlers.forEach { $0() }
        }
    }

    private final class Node: PlatformAccessibilityNode {
        let label: String?
        let role: PlatformAccessibilityRole
        let value: Any?
        let isElement: Bool
        let screenFrame: CGRect
        let parent: Any? = nil
        var makeChildren: () -> [Any]
        var children: [Any]? { makeChildren() }

        init(_ label: String?, _ role: PlatformAccessibilityRole = .group, value: Any? = nil, isElement: Bool = true,
             screenFrame: CGRect = .zero, children: @escaping () -> [Any] = { [] }) {
            self.label = label
            self.role = role
            self.value = value
            self.isElement = isElement
            self.screenFrame = screenFrame
            makeChildren = children
        }
    }

    func testReadsChangesMadeWhileInstallingSourceObserver() {
        let source = Source()
        source.beforeObserving = { [weak source] in
            source?.state = LinuxAccessibilityState(reduceMotion: true, screenReaderEnabled: true)
        }
        let accessibility = LinuxAccessibility(source: source)
        XCTAssertTrue(accessibility.reduceMotion)
        XCTAssertTrue(accessibility.voiceOverEnabled)
        accessibility.announce("Ready")
        XCTAssertEqual(source.announcements, ["Ready"])
    }

    func testNotifiesDisplayAndAssistiveChannelsIndependently() {
        let source = Source()
        var displayCalls = 0
        var assistiveCalls = 0

        do {
            let accessibility = LinuxAccessibility(source: source, deliver: { $0() })
            let displayObs = accessibility.observeDisplayOptions { displayCalls += 1 }
            let assistiveObs = accessibility.observeAssistiveTechnology { assistiveCalls += 1 }

            source.emitChange()
            XCTAssertEqual(displayCalls, 0)
            XCTAssertEqual(assistiveCalls, 0)

            source.state.reduceMotion = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 0)
            XCTAssertTrue(accessibility.reduceMotion)

            source.state.screenReaderEnabled = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)
            XCTAssertTrue(accessibility.voiceOverEnabled)

            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)

            displayObs.cancel()
            assistiveObs.cancel()
            source.state.reduceTransparency = true
            source.state.switchControlEnabled = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)
            XCTAssertEqual(source.cancelled, 0)
        }

        XCTAssertEqual(source.cancelled, 1)
    }

    func testAnnouncesOnlyWhenScreenReaderEnabledAndSanitizes() {
        let source = Source()
        let accessibility = LinuxAccessibility(source: source, maxAnnouncementUTF16Units: 6, deliver: { $0() })

        accessibility.announce("Hello")
        XCTAssertTrue(source.announcements.isEmpty)

        source.state.screenReaderEnabled = true
        accessibility.refresh()
        accessibility.announce("  \t\0  ")
        XCTAssertTrue(source.announcements.isEmpty)

        accessibility.announce("  hi\0there!  ")
        accessibility.announce("12345🦋")
        XCTAssertEqual(source.announcements, ["hither", "12345"])
    }

    func testCancellingObserverCanReleaseAnotherObservation() {
        let accessibility = LinuxAccessibility(source: Source(), deliver: { $0() })
        let observation = accessibility.observeAssistiveTechnology { [other = accessibility.observeDisplayOptions({})] in
            other.cancel()
        }
        let cancelled = expectation(description: "nested observation cancelled")
        DispatchQueue.global().async {
            observation.cancel()
            cancelled.fulfill()
        }
        withExtendedLifetime(accessibility) {
            wait(for: [cancelled], timeout: 2)
        }
    }

    func testRemovesNullsBeforeTrimmingAndLimitingAnnouncements() {
        let source = Source(LinuxAccessibilityState(screenReaderEnabled: true))
        let accessibility = LinuxAccessibility(source: source, maxAnnouncementUTF16Units: 4)
        accessibility.announce("\0 \n \0")
        accessibility.announce("\0   test  \0")
        accessibility.announce("ok \0")
        accessibility.announce("abcx\0\u{301}")
        XCTAssertEqual(source.announcements, ["test", "ok", "abc"])
    }

    func testReadingOrderPrependsHeader() {
        let accessibility = LinuxAccessibility(source: Source(), deliver: { $0() })
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: nil) as? [String], ["a", "b"])
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: (items: ["h"], frame: .zero)) as? [String], ["h", "a", "b"])
    }

    private func labels(_ elements: [Any]) -> [String] {
        elements.map { ($0 as? Node)?.label ?? "?" }
    }

    func testReadingOrderFollowsTheScreenInBothDirections() {
        let previous = Platform.current
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        defer { Platform.install(previous) }
        let screen = LinuxDisplayLayout([LinuxMonitor(name: "eDP-1", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080))]).screens[0].frame
        func frame(left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
            CGRect(x: left, y: screen.maxY - top - height, width: width, height: height)
        }
        let back = Node("back", screenFrame: frame(left: 8, top: 8, width: 40, height: 28))
        let title = Node("title", screenFrame: frame(left: 60, top: 10, width: 240, height: 24))
        let badge = Node("badge", screenFrame: frame(left: 270, top: 14, width: 20, height: 16))
        let menu = Node("menu", screenFrame: frame(left: 312, top: 8, width: 40, height: 28))
        let list = Node("list", screenFrame: frame(left: 0, top: 44, width: 360, height: 500))
        let header = (items: [menu, back] as [Any], frame: frame(left: 0, top: 0, width: 360, height: 44))
        let accessibility = LinuxAccessibility(source: Source())
        for (isRightToLeft, expected) in [(false, ["back", "title", "badge", "menu", "list"]), (true, ["menu", "title", "badge", "back", "list"])] {
            windows.applicationIsRightToLeft = isRightToLeft
            XCTAssertEqual(labels(accessibility.readingOrder([list, menu, badge, title, back], header: nil)), expected)
            XCTAssertEqual(labels(accessibility.readingOrder([list, badge, title], header: header)), expected)
        }
    }

    func testReadingOrderIsKeptWhenTheLayoutGivesNone() {
        let accessibility = LinuxAccessibility(source: Source())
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
        let order = LinuxAccessibility(source: Source()).readingOrder(children, header: header)
        XCTAssertEqual(labels(order), ["largest", "top edge", "menu", "tall", "below", "flat"])
    }

    func testFramesThatAreNotFiniteCountAsEmpty() {
        let accessibility = LinuxAccessibility(source: Source())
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
        let accessibility = LinuxAccessibility(source: Source())
        XCTAssertEqual(accessibility.audit(window), [
            "unlabeledControl: Node(Chats) > Node",
            "unlabeledImage: Node(Chats) > Node > Node",
            "unlabeledControl: Node(Chats) > Node > Node",
            "emptyText: Node(Chats) > Node",
        ])
        for role in [.button, .checkBox, .incrementor, .link, .radioButton, .slider] as [PlatformAccessibilityRole] {
            XCTAssertEqual(accessibility.audit(Node(nil, role)), ["unlabeledControl: Node"])
        }
        XCTAssertEqual(accessibility.audit(Node(nil, .busyIndicator)) + accessibility.audit(Node(nil)) + accessibility.audit(Source()), [])
    }

    func testAuditReachesNodesMadeOnDemandAndStopsInAnEndlessTree() {
        let accessibility = LinuxAccessibility(source: Source())
        XCTAssertEqual(accessibility.audit(Node("list") { (0..<5).map { _ in Node("row") { [Node(nil, .button)] } } }).count, 5)
        func endless() -> Node { Node(nil, .button) { [endless()] } }
        XCTAssertEqual(accessibility.audit(endless()).count, 64)
        XCTAssertEqual(accessibility.audit(Node("list") { (0..<100_050).map { _ in Node(nil, .button) } }).count, 99_999)
    }
}
