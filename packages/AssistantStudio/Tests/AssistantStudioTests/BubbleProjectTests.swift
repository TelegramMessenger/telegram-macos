import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
@_spi(LoomTools) import LoomUI
import LoomWidgets
import XCTest
@testable import AssistantStudio

final class BubbleProjectTests: StudioTestCase {
    static let game = #"""
    import hud from "./parts/hud.loom"
    import rules from "./parts/rules.loom"
    import p2d

    state pearls = 5
    state score = 0
    state falling = false

    func drop() {
        if !falling && pearls > 0 {
            falling = true
            pearls -= 1
            p2d.place("pearl", 96, 18)
        }
    }

    on sensor(zone, other) {
        if other == "pearl" && falling {
            score += rules.points(zone)
            falling = false
        }
    }

    VStack(spacing: 8) {
        hud.Header(score: score, pearls: pearls)
        Physics(gravity: [0, 520], tickHz: 15) {
            for i in range(3) key i {
                Rect().fill(i == 1 ? "#68c4ab" : "#437d80").frame(width: 70, height: 14).offset(x: i * 72, y: 166).body(.sensor).id(i == 1 ? "middle" : "side\(i)")
            }
            if falling {
                Circle().fill("#fff2cf").frame(width: 12, height: 12).offset(x: 96, y: 12).body(.dynamic, shape: .circle).id("pearl")
            }
        }.frame(width: 216, height: 184).background("#173b43").cornerRadius(10).clip()
        Button("Drop") { drop() }.disabled(falling || pearls == 0).id("drop")
    }.padding(10).fillWidth()
    """#

    static let hud = #"""
    component Header(score = 0, pearls = 0) {
        HStack {
            Text("Pearl Drop").font(size: 17, weight: .bold)
            Spacer()
            Text("\(score) pts").font(.headline).id("score")
            Text("\(pearls) left").font(.caption).color(.secondary).id("left")
        }
    }
    """#

    static let rules = #"""
    func points(zone) = zone == "middle" ? 3 : 1
    """#

    static let gameTest = #"""
    test "drops a pearl" {
        tap("drop")
        expect(element("left").text == "4 left")
    }
    """#

    private func makeGame(_ id: String = "assistant.pearl-drop") {
        ok(agent.perform("addon_new", ["kind": "bubble", "name": "Pearl Drop", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": [
            "documents/main.loom": Self.game,
            "documents/parts/hud.loom": Self.hud,
            "documents/parts/rules.loom": Self.rules,
            "documents/hud.loom": NSNull(),
            "tests/main.test.loom": Self.gameTest
        ]]))
    }

    func testMultiFileProjectCompilesAndRendersAsABubbleWithoutGrants() throws {
        let id = "assistant.pearl-drop"
        makeGame(id)
        XCTAssertThrowsError(try studio.bubble(id), "an untested project is never sent")
        let check = agent.perform("addon_check", ["id": id])
        ok(check)
        XCTAssertEqual((check["places"] as? [[String: Any]])?.first?["point"] as? String, "message")
        let test = agent.perform("addon_test", ["id": id])
        XCTAssertEqual(test["passed"] as? Bool, true, "\(test)")
        let smoke = try XCTUnwrap((test["smoke"] as? [[String: Any]])?.first { $0["point"] as? String == "message" })
        XCTAssertEqual(smoke["ok"] as? Bool, true, "\(smoke)")
        XCTAssertEqual(smoke["grants"] as? [String], [])

        let bubble = try studio.bubble(id)
        XCTAssertEqual(bubble.entry, "documents/main.loom")
        XCTAssertEqual(Set(bubble.files.keys), ["plugin.json", "documents/main.loom", "documents/parts/hud.loom", "documents/parts/rules.loom", "tests/main.test.loom"])
        let manifest = try XCTUnwrap(StudioJSON.object(Data(try XCTUnwrap(bubble.files["plugin.json"]).utf8)))
        XCTAssertEqual((manifest["permissions"] as? [Any])?.count, 0)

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

        let preview = agent.perform("addon_preview", ["id": id, "theme": "night"])
        ok(preview)
        png(preview)
        XCTAssertEqual(preview["point"] as? String, "message")
        XCTAssertTrue(texts(preview).contains("Pearl Drop"), "\(texts(preview))")
    }

    func testBubbleDocumentsRunInTheGameProfileOnly() throws {
        let id = "assistant.reader"
        ok(agent.perform("addon_new", ["kind": "bubble", "name": "Reader", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": [
            "plugin.json": #"{"name": "Reader", "version": "1.0.0", "documents": {"main": "documents/main.loom"}, "permissions": [{"id": "chats.read", "required": true, "reason": "Show chats."}], "extensions": [{"point": "message", "id": "bubble", "document": "main", "title": "Reader"}]}"#,
            "documents/main.loom": "import telegram\nstate chats = [] from telegram.chats.list(folder: \"root\")\nText(\"\\(count(chats ?? []))\").id(\"count\")"
        ]]))
        let check = agent.perform("addon_check", ["id": id])
        XCTAssertEqual(check["ok"] as? Bool, false)
        XCTAssertNotNil(check["error"], "\(check)")
    }

    func testInstallFromTheBubbleShowsTheSheetOnceAndInstalls() throws {
        let id = "assistant.pearl-drop"
        makeGame(id)
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        let bubble = try studio.bubble(id)
        try FileManager.default.removeItem(at: root.appendingPathComponent("studio/drafts/\(id)"))
        studio = AssistantStudio(environment: studio.environment)

        var reply: [String: Any]?
        studio.installBubble(bubble.files, summary: "Installed from the chat") { reply = $0 }
        XCTAssertTrue(waitUntil(10) { reply != nil })
        ok(reply ?? [:])
        XCTAssertEqual(user.sheets.count, 1)
        XCTAssertTrue(user.sheets[0].detail.hasPrefix(AssistantStudio.attribution), user.sheets[0].detail)
        XCTAssertEqual(user.sheets[0].permissions, [])
        let record = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(record.manifest.messageEntry?.id, "bubble")
        XCTAssertNotNil(studio.origin(of: id))
        XCTAssertEqual(reply?["places"] as? [String], record.manifest.places(localize: { $0 }))
    }

    func testDeclinedInstallChangesNothing() throws {
        let id = "assistant.pearl-drop"
        makeGame(id)
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        let bubble = try studio.bubble(id)
        user.installs = [.decline]
        var reply: [String: Any]?
        studio.installBubble(bubble.files, summary: "Installed from the chat") { reply = $0 }
        XCTAssertTrue(waitUntil(10) { reply != nil })
        XCTAssertEqual(reply?["ok"] as? Bool, false)
        XCTAssertEqual(reply?["kind"] as? String, "declined")
        XCTAssertNil(registry.record(id))
    }
}
