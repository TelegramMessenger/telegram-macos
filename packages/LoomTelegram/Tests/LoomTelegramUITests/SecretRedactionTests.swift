import Foundation
import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

extension SecretRedactionTests {
    func testAgentTreeRedactsSecureFieldsAndEchoes() throws {
        let view = LoomPlatformView.openPage(document: try document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["show": .bool(true), "pwd": .string("hunter22"), "name": .string("Ann")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        view.tap(try XCTUnwrap(view.findTappable("Go")))
        view.updateNow()
        let tree = view.agentTree(limit: 400)
        let dump = "\(tree)"
        XCTAssertFalse(dump.contains("hunter22"), dump)
        XCTAssertTrue(dump.contains("Ann"))
        XCTAssertTrue(tree.contains { $0["secure"] as? Bool == true && $0["text"] as? String == LoomRustSession.redacted })
        XCTAssertTrue(tree.contains { $0["id"] as? String == "echo" && $0["text"] as? String == LoomRustSession.redacted })
        XCTAssertNil(view.findTappable("hunter"), "a secure field's text is no tap target, so taps can't probe it")
    }

    func testAccessibilityValueOfSecureFieldIsHidden() throws {
        let view = LoomPlatformView.openPage(document: try document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["show": .bool(true), "pwd": .string("hunter22")], frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        let fields = view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
        let password = try XCTUnwrap(fields.first { $0.accessibilitySubrole() == .secureTextField })
        XCTAssertNil(password.accessibilityValue())
    }

    func testRenderToolRedactsStateEventsAndTree() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-secret-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: LoomPrelude.telegram, context: { LoomUIContext(theme: .light, localize: { $0 }) })
        let tools = LoomAgentTools(host: host)
        let result = tools.call("loom_render", ["source": source, "width": 300, "height": 400, "state": ["show": true, "name": "Ann"], "actions": [["set": ["pwd": "hunter22"]], ["tap": "Go"]]])
        let state = try XCTUnwrap(result["state"] as? [String: Any])
        XCTAssertEqual(state["pwd"] as? String, LoomRustSession.redacted)
        XCTAssertEqual(state["copy"] as? String, LoomRustSession.redacted)
        XCTAssertEqual(state["name"] as? String, "Ann")
        let events = try XCTUnwrap(result["events"] as? [[String: Any]])
        XCTAssertEqual(events.first?["args"] as? [String], [LoomRustSession.redacted, "Ann"])
        let json = String(data: try JSONSerialization.data(withJSONObject: result.filter { $0.key != "png" }), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("hunter22"), json)
    }
}
