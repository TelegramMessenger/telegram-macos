import XCTest
@testable import PlatformServices

final class PlatformAccessibilityInspectionTests: XCTestCase {
    private class Node: PlatformAccessibilityNode {
        var role = PlatformAccessibilityRole.button
        var label: String?
        var value: Any?
        var isElement = true
        var isSecure = false
        var isEnabled = true
        var isSelected = false
        var isFocused = false
        var screenFrame = CGRect.zero
        weak var container: AnyObject?
        var parent: Any? { container }
        var children: [Any]?
        var actions: [PlatformAccessibilityAction]?
        var commands: [PlatformAccessibilityCommand] = []
        var answers = true
        private(set) var performed: [PlatformAccessibilityCommand] = []
        private(set) var focus: [Bool] = []

        init(in container: AnyObject? = nil) { self.container = container }

        func perform(_ command: PlatformAccessibilityCommand) -> Bool {
            performed.append(command)
            return answers
        }

        func focusChanged(_ focused: Bool) { focus.append(focused) }
    }

    private final class Window: PlatformWindow {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 1
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint.zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class Host: PlatformHost {
        var frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        var exposedBounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        var isHidden = false
        var alphaValue: CGFloat = 1
        let isFlipped = true
        let parentHost: PlatformHost?
        var window: PlatformWindow?

        init(in parent: PlatformHost? = nil, window: PlatformWindow? = nil) { (parentHost, self.window) = (parent, window) }

        var bounds: CGRect { frame }
        var isConcealed: Bool { isHidden || parentHost?.isConcealed == true }
        var hostWindow: PlatformWindow? { window ?? parentHost?.hostWindow }
        var subhosts: [PlatformHost] { [] }
        func isWithin(_ ancestor: PlatformHost) -> Bool { self === ancestor || parentHost?.isWithin(ancestor) == true }
        func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
        func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
        func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
        func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
        func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
        func removeFromSuperview() {}
        func deliver(_ event: PlatformInputEvent) {}
        func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private let window = Window()
    private lazy var content = Host(window: window)
    private lazy var panel = Host(in: content)

    private func inspect(_ object: AnyObject) throws -> PlatformInspectedElement {
        try XCTUnwrap(Platform.headless().accessibility.inspect(object))
    }

    private func names(_ objects: [AnyObject]) -> [ObjectIdentifier] { objects.map { ObjectIdentifier($0) } }

    func testOnlyNodesAreInspected() {
        let accessibility = Platform.headless().accessibility
        XCTAssertNil(accessibility.inspect(panel))
        XCTAssertNil(accessibility.inspect(window))
        XCTAssertNil(accessibility.inspect(NSObject()))
        XCTAssertNotNil(accessibility.inspect(Node()))
    }

    func testEveryRoleHasAPlainName() throws {
        let names: [PlatformAccessibilityRole: String] = [
            .busyIndicator: "progress", .button: "button", .checkBox: "checkbox", .group: "group", .image: "image", .incrementor: "stepper", .link: "link",
            .radioButton: "radio", .slider: "slider", .staticText: "text"
        ]
        let node = Node()
        for (role, name) in names {
            node.role = role
            XCTAssertEqual(try inspect(node).role, name)
        }
    }

    func testFactsComeFromTheNode() throws {
        let node = Node()
        (node.label, node.value, node.isSelected, node.isFocused) = ("Volume", 3, true, true)
        let element = try inspect(node)
        XCTAssertEqual(element.label, "Volume")
        XCTAssertEqual(element.value as? Int, 3)
        XCTAssertTrue(element.isElement && element.isEnabled && element.isSelected && element.isFocused && !element.isExpanded)
        (node.isElement, node.isEnabled, node.isSelected, node.isFocused) = (false, false, false, false)
        XCTAssertFalse(element.isElement || element.isEnabled || element.isSelected || element.isFocused)
        XCTAssertNil(element.title ?? element.identifier ?? element.placeholder)
        XCTAssertNil(element.rows)
    }

    func testASecureNodeKeepsItsValue() throws {
        let node = Node()
        (node.role, node.value, node.isSecure) = (.staticText, "hunter2", true)
        let element = try inspect(node)
        XCTAssertEqual(element.role, "secure_field")
        XCTAssertNil(element.value)
    }

    func testContainersLeadToTheWindow() throws {
        let row = Node(in: panel), button = Node(in: row)
        let element = try inspect(button)
        XCTAssertEqual(names(element.containers), names([button, row, panel, content, window]))
        for container in [button, row, panel, content, window] as [AnyObject] { XCTAssertTrue(element.isInside(container)) }
        XCTAssertFalse(element.isInside(Host()) || element.isInside(Node()) || element.isInside(Window()))
        XCTAssertTrue(element.parent === row)
        XCTAssertEqual(element.windowFrame, window.frame)
        XCTAssertNil(try inspect(Node()).windowFrame)
        XCTAssertNil(try inspect(Node()).parent)
    }

    func testAPathStepNamesWhatTheWalkCannotSee() throws {
        let row = Node(in: panel), button = Node(in: row)
        XCTAssertEqual(names(try inspect(row).pathStep), names([window, content, panel, row]))
        XCTAssertEqual(names(try inspect(button).pathStep), names([button]))
    }

    func testANodeWithoutAnOutermostContainerCountsAsInsideOfEverything() throws {
        let node = Node()
        node.container = node
        let element = try inspect(node)
        XCTAssertGreaterThan(element.containers.count, 1)
        XCTAssertTrue(element.isInside(panel))
    }

    func testOnlyNodesAreChildren() throws {
        let node = Node(), child = Node(in: node)
        XCTAssertTrue(try inspect(node).children.isEmpty)
        node.children = ["text", panel, child, 7]
        XCTAssertEqual(names(try inspect(node).children), names([child]))
    }

    func testANodeIsVisibleWhereItsFrameIs() throws {
        let node = Node(), bounds = CGRect(x: 0, y: 0, width: 100, height: 100), element = try inspect(node)
        XCTAssertTrue(element.isVisible(within: bounds))
        node.screenFrame = CGRect(x: 90, y: 90, width: 20, height: 20)
        XCTAssertTrue(element.isVisible(within: bounds))
        node.screenFrame = CGRect(x: 100, y: 0, width: 20, height: 20)
        XCTAssertFalse(element.isVisible(within: bounds))
        XCTAssertTrue(element.isVisible(within: nil))
        node.screenFrame = CGRect(x: 120, y: 20, width: -40, height: -10)
        XCTAssertTrue(element.isVisible(within: bounds))
        node.screenFrame.origin.x = 160
        XCTAssertFalse(element.isVisible(within: bounds))
    }

    func testNothingInAConcealedHostIsVisible() throws {
        let element = try inspect(Node(in: panel))
        XCTAssertTrue(element.isVisible(within: nil) && element.isOnScreen)
        content.isHidden = true
        XCTAssertFalse(element.isVisible(within: nil) || element.isOnScreen)
        content.isHidden = false
        content.alphaValue = 0
        XCTAssertFalse(element.isVisible(within: nil))
        content.alphaValue = 1
        panel.exposedBounds = .zero
        XCTAssertFalse(element.isVisible(within: nil))
        XCTAssertTrue(element.isOnScreen)
    }

    func testANodeWithoutAWindowIsNotOnScreen() throws {
        let host = Host(), row = Node(in: host)
        XCTAssertFalse(try inspect(row).isOnScreen)
        XCTAssertFalse(try inspect(Node(in: row)).isOnScreen)
        host.window = window
        XCTAssertTrue(try inspect(row).isOnScreen)
        XCTAssertTrue(try inspect(Node()).isOnScreen)
    }

    func testOnlyAnOfferedPressIsPerformed() throws {
        let node = Node(), element = try inspect(node)
        XCTAssertFalse(element.press() || element.click())
        XCTAssertTrue(node.performed.isEmpty)
        node.commands = [.showMenu, .press]
        XCTAssertTrue(element.press())
        XCTAssertEqual(node.performed, [.press])
        node.answers = false
        XCTAssertFalse(element.press())
    }

    func testActionsAnswerWhatTheNodeAnswers() throws {
        let node = Node(), element = try inspect(node)
        XCTAssertTrue(element.actions.isEmpty)
        node.actions = [PlatformAccessibilityAction("Pin") { true }, PlatformAccessibilityAction("Mute") { false }]
        XCTAssertEqual(element.actions.map(\.name), ["Pin", "Mute"])
        XCTAssertEqual(element.actions.map { $0.perform() }, [.done, .failed])
    }

    func testANodeTakesFocusAndNoValues() throws {
        let node = Node(), element = try inspect(node)
        element.focus()
        XCTAssertEqual(node.focus, [true])
        XCTAssertFalse(element.setNumber(3) || element.replaceText(with: "text"))
        XCTAssertEqual(element.scroll(.down), .unavailable)
        XCTAssertTrue(node.performed.isEmpty)
    }
}
