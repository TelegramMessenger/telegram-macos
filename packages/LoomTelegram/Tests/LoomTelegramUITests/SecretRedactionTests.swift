import Foundation
import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SecretRedactionTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    state pwd = ""
    state name = ""
    state copy = ""
    state show = false
    VStack(spacing: 8) {
        InputRow(text: $name, id: "name", placeholder: "Name")
        if show { InputRow(text: $pwd, id: "password", placeholder: "Password", secure: true) }
        Text(copy).id("echo")
        Button("Go") { copy = pwd; emit("submit", pwd, name) }
    }
    """

    private func document() throws -> Document {
        try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: nil, trust: .user)
    }

    func testSecureSlotsAreFoundStaticallyAndLive() throws {
        let doc = try document()
        XCTAssertEqual(doc.secretSlots, [doc.slot(named: "pwd")!])
        let plain = try LoomCompilation.document("state a = \"\"\nTextField(\"x\", text: $a)", prelude: nil, libraries: nil, trust: .user)
        XCTAssertTrue(plain.secretSlots.isEmpty)
        let dynamic = try LoomCompilation.document("state a = \"\"\nstate s = true\nTextField(\"x\", text: $a).secure(s)", prelude: nil, libraries: nil, trust: .user)
        XCTAssertEqual(dynamic.secretSlots, [0])
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertEqual(view.runtime.secretSlotNames, ["pwd"])
    }

    func testAgentTreeRedactsSecureFieldsAndEchoes() throws {
        let view = LoomView(document: try document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["show": .bool(true), "pwd": .string("hunter22"), "name": .string("Ann")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        view.tap(try XCTUnwrap(view.findTappable("Go")))
        view.updateNow()
        let tree = view.agentTree(limit: 400)
        let dump = "\(tree)"
        XCTAssertFalse(dump.contains("hunter22"), dump)
        XCTAssertTrue(dump.contains("Ann"))
        XCTAssertTrue(tree.contains { $0["secure"] as? Bool == true && $0["text"] as? String == LoomRuntime.redacted })
        XCTAssertTrue(tree.contains { $0["id"] as? String == "echo" && $0["text"] as? String == LoomRuntime.redacted })
        XCTAssertNil(view.findTappable("hunter"), "a secure field's text is no tap target, so taps can't probe it")
    }

    func testAccessibilityValueOfSecureFieldIsHidden() throws {
        let view = LoomView(document: try document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["show": .bool(true), "pwd": .string("hunter22")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let field = try XCTUnwrap(view.elements { $0.kind == .textField && $0.style.secure }.first)
        XCTAssertNil(view.accessibilityInfo(for: field, prefix: "").value)
    }

    func testReloadDropsSecureState() throws {
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomView(document: try document(), context: context, initialState: ["show": .bool(true), "pwd": .string("hunter22"), "name": .string("Ann")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let leak = try LoomCompilation.document("state pwd = \"\"\nstate name = \"\"\nVStack { Text(pwd).id(\"leak\"); Text(name) }", prelude: nil, libraries: nil, trust: .user)
        view.update(context: context, document: leak)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "pwd"), .string(""))
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Ann"))
    }

    func testRenderToolRedactsStateEventsAndTree() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-secret-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: LoomPrelude.telegram, context: { LoomUIContext(theme: .light, localize: { $0 }) })
        let tools = LoomAgentTools(host: host)
        let result = tools.call("loom_render", ["source": source, "width": 300, "height": 400, "state": ["show": true, "name": "Ann"], "actions": [["set": ["pwd": "hunter22"]], ["tap": "Go"]]])
        let state = try XCTUnwrap(result["state"] as? [String: Any])
        XCTAssertEqual(state["pwd"] as? String, LoomRuntime.redacted)
        XCTAssertEqual(state["copy"] as? String, LoomRuntime.redacted)
        XCTAssertEqual(state["name"] as? String, "Ann")
        let events = try XCTUnwrap(result["events"] as? [[String: Any]])
        XCTAssertEqual(events.first?["args"] as? [String], [LoomRuntime.redacted, "Ann"])
        let json = String(data: try JSONSerialization.data(withJSONObject: result.filter { $0.key != "png" }), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("hunter22"), json)
    }
}
