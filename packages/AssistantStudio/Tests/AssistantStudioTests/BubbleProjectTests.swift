import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
@_spi(LoomTools) import LoomUI
import LoomWidgets
import XCTest
@_spi(StudioLab) @testable import AssistantStudio

final class BubbleProjectTests: StudioTestCase {
    static let game = "import hud from \"./parts/hud.loom\"\nimport rules from \"./parts/rules.loom\"\nstate pearls = 5\nstate score = 0\nfunc drop() { if pearls > 0 { pearls -= 1; score += rules.points(\"middle\") } }\nVStack { hud.Header(score: score, pearls: pearls); Button(\"Drop\") { drop() }.id(\"drop\") }.fillWidth()"
    static let hud = "component Header(score = 0, pearls = 0) { HStack { Text(\"Pearl Drop\"); Text(\"\\(score) pts\").id(\"score\"); Text(\"\\(pearls) left\").id(\"left\") } }"
    static let rules = "func points(zone) = zone == \"middle\" ? 3 : 1"
    static let gameTest = #"test "drops a pearl" { tap("drop"); expect(element("left").text == "4 left") }"#

    private func makeGame(_ id: String = "assistant.pearl-drop") {
        ok(agent.perform("addon_new", ["kind": "bubble", "name": "Pearl Drop", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": [
            "documents/main.loom": Self.game, "documents/parts/hud.loom": Self.hud, "documents/parts/rules.loom": Self.rules,
            "documents/hud.loom": NSNull(), "tests/main.test.loom": Self.gameTest
        ]]))
    }

    func testMultiFileProjectCompilesAndRendersAsABubbleWithoutGrants() throws {
        let id = "assistant.pearl-drop"
        makeGame(id)
        XCTAssertThrowsError(try studio.bubble(id))
        let check = agent.perform("addon_check", ["id": id])
        ok(check)
        XCTAssertEqual((check["places"] as? [[String: Any]])?.first?["point"] as? String, "message")
        let test = agent.perform("addon_test", ["id": id])
        XCTAssertEqual(test["passed"] as? Bool, true)
        let smoke = try XCTUnwrap((test["smoke"] as? [[String: Any]])?.first { $0["point"] as? String == "message" })
        XCTAssertEqual(smoke["grants"] as? [String], [])

        let bubble = try studio.bubble(id)
        XCTAssertEqual(bubble.entry, "documents/main.loom")
        XCTAssertEqual(Set(bubble.files.keys), ["plugin.json", "documents/main.loom", "documents/parts/hud.loom", "documents/parts/rules.loom", "tests/main.test.loom"])
        let package = try XCTUnwrap(bubble.widgetPackage)
        XCTAssertEqual(package.files.count, 3)
        let document = try LoomCompiler.compile(package.source, libraries: LoomWidgetProfile.libraries, trust: .untrusted,
                                                modules: { try package.module($0, importer: $1) }, sourceID: package.entry)
        try LoomWidgetProfile.validate(document)
        XCTAssertNil(LoomWidgetProfile.libraries.violation(document, trust: .untrusted))
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false, ask: { _ in }, request: { _, done in done(.failure(.notAllowed)) })
        let view = session.makeView(width: 360)
        view.frame.size.height = session.height(for: 360, fixed: 0)
        view.updateNow()
        XCTAssertEqual(view.trust, .untrusted)
        XCTAssertEqual(view.element(id: "score")?.style.text, "0 pts")
        XCTAssertTrue(try XCTUnwrap(view.runtime.libraries).libraries.keys.allSatisfy { !["telegram", "store", "network", "plugin"].contains($0) })

        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let preview = agent.perform("addon_preview", ["id": id, "theme": "night"])
        ok(preview)
        png(preview)
        XCTAssertTrue(texts(preview).contains("Pearl Drop"))
    }

    func testBubbleDocumentsRunInTheGameProfileOnly() {
        let id = "assistant.reader"
        ok(agent.perform("addon_new", ["kind": "bubble", "name": "Reader", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": [
            "plugin.json": #"{"name": "Reader", "version": "1.0.0", "documents": {"main": "documents/main.loom"}, "permissions": [{"id": "chats.read", "required": true, "reason": "Show chats."}], "extensions": [{"point": "message", "id": "bubble", "document": "main", "title": "Reader"}]}"#,
            "documents/main.loom": "import telegram\nstate chats = [] from telegram.chats.list(folder: \"root\")\nText(\"\\(count(chats ?? []))\").id(\"count\")"
        ]]))
        XCTAssertEqual(agent.perform("addon_check", ["id": id])["ok"] as? Bool, false)
    }

    func testInstallAndDeclineFromBubble() throws {
        let id = "assistant.pearl-drop"
        makeGame(id)
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        let bubble = try studio.bubble(id)

        user.installs = [.decline]
        var declined: [String: Any]?
        studio.installBubble(bubble.files, summary: "Installed from chat") { declined = $0 }
        XCTAssertTrue(waitUntil(10) { declined != nil })
        XCTAssertEqual(declined?["kind"] as? String, "declined")
        XCTAssertNil(registry.record(id))

        try FileManager.default.removeItem(at: root.appendingPathComponent("studio/drafts/\(id)"))
        studio = AssistantStudio(environment: studio.environment)
        var reply: [String: Any]?
        studio.installBubble(bubble.files, summary: "Installed from chat") { reply = $0 }
        XCTAssertTrue(waitUntil(10) { reply != nil })
        ok(reply ?? [:])
        XCTAssertEqual(user.sheets.last?.permissions, [])
        let record = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(record.manifest.messageEntry?.id, "bubble")
        XCTAssertNotNil(studio.origin(of: id))
    }
}
