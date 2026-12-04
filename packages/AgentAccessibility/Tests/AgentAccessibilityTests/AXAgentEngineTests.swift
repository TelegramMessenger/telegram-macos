import AppKit
import XCTest
@testable import AgentAccessibility

final class FakeElement: NSAccessibilityElement {
    var presses = 0
    var customNames: [String] = []

    static func make(_ role: NSAccessibility.Role, label: String? = nil, value: Any? = nil, subrole: NSAccessibility.Subrole? = nil, element: Bool = true, children: [NSObject] = []) -> FakeElement {
        let item = FakeElement()
        item.setAccessibilityRole(role)
        if let subrole {
            item.setAccessibilitySubrole(subrole)
        }
        item.setAccessibilityLabel(label)
        item.setAccessibilityValue(value)
        item.setAccessibilityElement(element)
        item.setAccessibilityEnabled(true)
        item.setAccessibilityChildren(children)
        for child in children {
            (child as? NSAccessibilityElement)?.setAccessibilityParent(item)
        }
        return item
    }

    override func accessibilityPerformPress() -> Bool {
        presses += 1
        return true
    }
}

final class PasscodeLockView: NSView {}

final class AXAgentEngineTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testOutlineHasRolesStatesAndIds() {
        let engine = AXAgentEngine()
        let tab = FakeElement.make(.radioButton, label: "Chats", subrole: NSAccessibility.Subrole(rawValue: "AXTabButton"))
        tab.setAccessibilitySelected(true)
        let root = FakeElement.make(.group, element: false, children: [
            FakeElement.make(.staticText, value: "Notifications"),
            FakeElement.make(.button, label: "Mute"),
            FakeElement.make(.checkBox, label: "Show previews", value: NSNumber(value: 1), subrole: .switch),
            tab,
        ])
        let snapshot = engine.snapshot([AXAgentRoot(root, screen: ["SettingsUI.NotificationSettingsController"])])
        XCTAssertEqual(snapshot.nodes.map(\.role), ["text", "button", "switch", "tab"])
        XCTAssertEqual(snapshot.nodes.map(\.id), ["s1e1", "s1e2", "s1e3", "s1e4"])
        XCTAssertEqual(snapshot.nodes[0].label, "Notifications")
        XCTAssertEqual(snapshot.nodes[2].states, ["on"])
        XCTAssertEqual(snapshot.nodes[3].states, ["selected"])
        XCTAssertTrue(snapshot.nodes[1].actions.contains("press"))
        XCTAssertTrue(snapshot.nodes[2].actions.contains("set_value"))
        XCTAssertTrue(snapshot.outline.contains("[s1e2] button “Mute” {press}"))
        XCTAssertFalse(snapshot.truncated)
    }

    func testUnlabeledContainersCollapseAndDuplicateTextIsSkipped() {
        let engine = AXAgentEngine()
        let row = FakeElement.make(.row, label: "Alice, online", children: [
            FakeElement.make(.staticText, value: "Alice"),
            FakeElement.make(.button, label: "Call"),
        ])
        let root = FakeElement.make(.group, element: false, children: [
            FakeElement.make(.group, element: false, children: [
                FakeElement.make(.group, element: false, children: [row]),
            ]),
            FakeElement.make(.image, element: true),
        ])
        let snapshot = engine.snapshot([AXAgentRoot(root)])
        XCTAssertEqual(snapshot.nodes.map(\.role), ["row", "button"])
        XCTAssertEqual(snapshot.nodes.map(\.depth), [0, 1])
    }

    func testBudgetCapsNodesAndCharacters() {
        let engine = AXAgentEngine()
        let buttons: [NSObject] = (0 ..< 500).map { FakeElement.make(.button, label: "Button \($0)") }
        let root = FakeElement.make(.group, element: false, children: buttons)
        let capped = engine.snapshot([AXAgentRoot(root)], options: AXAgentOptions(maxNodes: 50))
        XCTAssertEqual(capped.nodes.count, 50)
        XCTAssertTrue(capped.truncated)
        let small = engine.snapshot([AXAgentRoot(root)], options: AXAgentOptions(maxNodes: 500, maxChars: 400))
        XCTAssertLessThanOrEqual(small.outline.count, 400)
        XCTAssertTrue(small.truncated)
        XCTAssertLessThan(small.nodes.count, 20)
    }

    func testStaleIdsAreRefused() {
        let engine = AXAgentEngine()
        let button = FakeElement.make(.button, label: "Mute")
        let root = FakeElement.make(.group, element: false, children: [button])
        let first = engine.snapshot([AXAgentRoot(root)])
        let old = first.nodes[0].id
        XCTAssertNoThrow(try engine.target(old).get())
        let second = engine.snapshot([AXAgentRoot(root)])
        guard case .failure(.stale) = engine.target(old) else {
            return XCTFail("an id from an older snapshot must be stale")
        }
        XCTAssertNoThrow(try engine.target(second.nodes[0].id).get())
        guard case .failure(.invalid) = engine.target("e1") else {
            return XCTFail("a malformed id must be refused")
        }
        guard case .failure(.stale) = engine.target("s\(second.generation)e99") else {
            return XCTFail("an unknown index must be stale")
        }
    }

    func testPressAndCustomActionsAndSwitchValues() throws {
        let engine = AXAgentEngine()
        let button = FakeElement.make(.button, label: "Mute")
        var ran = 0
        button.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Pin", handler: {
            ran += 1
            return true
        })])
        let toggle = FakeElement.make(.checkBox, label: "Previews", value: NSNumber(value: 0), subrole: .switch)
        let root = FakeElement.make(.group, element: false, children: [button, toggle])
        let snapshot = engine.snapshot([AXAgentRoot(root)])
        XCTAssertEqual(snapshot.nodes[0].custom, ["Pin"])
        let target = try engine.target(snapshot.nodes[0].id).get()
        XCTAssertEqual(try engine.perform(.press, on: target).get(), "pressed")
        XCTAssertEqual(button.presses, 1)
        XCTAssertEqual(try engine.perform(.action, on: target, name: "pin").get(), "performed Pin")
        XCTAssertEqual(ran, 1)
        guard case .failure(.invalid) = engine.perform(.action, on: target, name: "Delete") else {
            return XCTFail("an unknown custom action must be refused")
        }
        let switchTarget = try engine.target(snapshot.nodes[1].id).get()
        XCTAssertEqual(try engine.perform(.setValue, on: switchTarget, value: "off").get(), "already off")
        XCTAssertEqual(try engine.perform(.setValue, on: switchTarget, value: "on").get(), "turned on")
        XCTAssertEqual(toggle.presses, 1)
    }

    func testProtectedScreensAndPasswordFieldsAreNotRead() {
        let engine = AXAgentEngine()
        let root = FakeElement.make(.group, element: false, children: [
            FakeElement.make(.staticText, value: "Balance 120 TON"),
            FakeElement.make(.button, label: "Send"),
        ])
        let wallet = engine.snapshot([AXAgentRoot(root, screen: ["WalletUI.WalletController"])])
        XCTAssertEqual(wallet.nodes.count, 1)
        XCTAssertEqual(wallet.nodes[0].role, "protected")
        XCTAssertFalse(wallet.outline.contains("120"))

        let lock = PasscodeLockView()
        let field = NSSecureTextField(string: "hunter2")
        lock.addSubview(field)
        let locked = engine.snapshot([AXAgentRoot(lock)])
        XCTAssertFalse(locked.outline.contains("hunter2"))
        XCTAssertTrue(locked.nodes.allSatisfy { $0.role == "protected" })

        let plain = NSView()
        let secret = NSSecureTextField(string: "hunter2")
        plain.addSubview(secret)
        let form = engine.snapshot([AXAgentRoot(plain)])
        XCTAssertFalse(form.outline.contains("hunter2"))
    }

    func testDeniedControlsAreMarkedBlocked() {
        let engine = AXAgentEngine()
        let root = FakeElement.make(.group, element: false, children: [
            FakeElement.make(.button, label: "Buy Stars"),
            FakeElement.make(.button, label: "Mute"),
            FakeElement.make(.button, label: "Delete Chat"),
        ])
        let snapshot = engine.snapshot([AXAgentRoot(root)])
        XCTAssertNotNil(snapshot.nodes[0].blocked)
        XCTAssertNil(snapshot.nodes[1].blocked)
        XCTAssertNil(snapshot.nodes[2].blocked)
    }

    func testTypicalScreenIsFast() {
        let engine = AXAgentEngine()
        let rows: [NSObject] = (0 ..< 40).map { index in
            FakeElement.make(.row, label: "Chat \(index), last message text", children: [
                FakeElement.make(.staticText, value: "Chat \(index)"),
                FakeElement.make(.button, label: "Mute \(index)"),
            ])
        }
        let root = FakeElement.make(.group, element: false, children: rows)
        let snapshot = engine.snapshot([AXAgentRoot(root)])
        XCTAssertEqual(snapshot.nodes.count, 80)
        XCTAssertLessThan(snapshot.milliseconds, 100)
    }
}
