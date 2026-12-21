import AppKit
import XCTest
@testable import LoomPlugins

final class PluginEngineVersionTests: XCTestCase {
    private typealias JSON = [String: Any]

    private func files(engine: String = "1.0.0", version: String = "1.0.0", source: String = "state context = [:]\nText(\"Hi\")",
                       entries: [JSON]? = nil, grants: [String] = [], bot: Bool = false) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.engine", name: "Engine", source: source, version: version, engine: engine,
                               permissions: pluginFixturePermissions(grants), entries: entries,
                               bot: bot ? ["username": "terminal_farm_game", "origin": "https://app1.tgcloud.ai", "key": String(repeating: "ab", count: 16)] : nil)
    }

    func testANewerEngineIsRefusedWithUpdateTelegramAndKeepsInstalledVersion() throws {
        XCTAssertEqual(LoomPluginVersion.current.description, "1.9.0")
        XCTAssertNoThrow(try LoomPluginPackage(files: files(engine: LoomPluginVersion.current.description)))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.10.0"))) { error in
            XCTAssertEqual(error as? LoomPluginEngineTooOld, LoomPluginEngineTooOld(required: try! LoomPluginVersion("1.10.0"), engine: .current))
            XCTAssertTrue(error.localizedDescription.hasPrefix("Update Telegram to use this plugin"))
        }
        let future = try files(engine: "2.0.0", entries: [["id": "holo", "point": "hologram", "document": "main", "title": "Holo"]])
        XCTAssertThrowsError(try LoomPluginPackage(files: future)) { XCTAssertTrue($0 is LoomPluginEngineTooOld) }
        let manifest = try LoomPluginPackage(files: files(engine: "1.3.0")).manifest
        XCTAssertThrowsError(try manifest.validate(engine: try LoomPluginVersion("1.2.0"))) {
            XCTAssertEqual(($0 as? LoomPluginEngineTooOld)?.engine.description, "1.2.0")
        }

        _ = NSApplication.shared
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-engine-"))
        try registry.install(registry.prepare(LoomPluginPackage(files: files())), consent: [])
        XCTAssertThrowsError(try registry.prepare(LoomPluginPackage(files: files(engine: "9.0.0", version: "2.0.0"))))
        XCTAssertEqual(registry.record("org.example.engine")?.manifest.version.description, "1.0.0")
    }

    func testEngineVersionFeatureGatingAndOrder() throws {
        XCTAssertTrue(LoomPluginEngine.needs(try LoomPluginPackage(files: files())).isEmpty)
        let cases: [(engine: String, expected: String, snippet: String, source: String, entries: [JSON]?, grants: [String], bot: Bool)] = [
            ("1.0.0", "1.1.0", "emptyChat", "state context = [:]\nText(\"Hi\")", [["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]], ["ui.page"], false),
            ("1.0.0", "1.2.0", "Physics", "import p2d\nstate context = [:]\non burst() { p2d.burst(10, 10, 4, 100, [\"secondary\"]) }\nPhysics(gravity: [0, 2600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }", nil, [], false),
            ("1.0.0", "1.3.0", "composerInput", "state context = [:]\nstate line = \"\"\non composerInput(text) { line = text }\nText(line)", nil, [], false),
            ("1.2.0", "1.4.0", "bot.call in main (1.4.0)", "import bot\nstate context = [:]\nstate answer = nil\non ping() { answer = await bot.call(\"ping\") }\nText(\"x\")", [["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]], ["ui.page", "bot.call"], true),
            ("1.4.0", "1.5.0", "Physics(continuous: true) in main (1.5.0)", "import p2d\nstate context = [:]\non tick(dt) { }\non walk() { p2d.steer(\"cow\", 200, 100, 60) }\nPhysics(continuous: true, gravity: [0, 0]) { Rectangle().frame(width: 10, height: 10).body(.dynamic).id(\"cow\") }", [["id": "page", "point": "page", "document": "main", "title": "Farm"]], ["ui.page"], false),
            ("1.5.0", "1.6.0", "haptic in main (1.6.0)", "import haptic\nstate context = [:]\non harvest() { haptic.tap(\"generic\") }\nText(\"x\")", nil, [], false),
            ("1.6.0", "1.7.0", "Scene3D .ascii in main (1.7.0)", "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box).ascii(.glow) }.ascii(cell: [6, 10], hueShift: 0.3).frame(height: 200)", nil, [], false),
            ("1.7.0", "1.8.0", ".footIK in main (1.8.0)", "state context = [:]\nScene3D(background: \"#101420\") { Model(\"farmer.glb\").footIK([\"foot_L\"]) }.frame(height: 200)", nil, ["assets.3d"], false),
            ("1.7.0", "1.8.0", "g3d.path in main (1.8.0)", "import g3d\nstate context = [:]\nstate r = []\non tap3d(id, x, y, z) { r = g3d.path(\"farm\", [0, 0], [x, z], 0.3) ?? [] }\nScene3D(background: \"#101420\") { NavGrid(\"farm\", size: [20, 20], blocked: [[0, 0, 1]]) }.frame(height: 200)", nil, [], false),
            ("1.7.0", "1.8.0", "several Scene3D views", "state context = [:]\nVStack {\nScene3D(background: \"#101420\") { Mesh(.box) }.frame(height: 100)\nScene3D(background: \"#000000\") { Mesh(.box) }.frame(height: 60)\n}", nil, [], false),
            ("1.8.0", "1.9.0", "in main (1.9.0)", "state context = [:]\nScene3D(background: \"#101420\") { Model(\"farmer.glb\").materialColors([\"hood\": \"#111111\"]) }.frame(height: 200)", nil, ["assets.3d"], false),
            ("1.8.0", "1.9.0", "in main (1.9.0)", "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box).material(.glyphs(\"#ffffff\", alphabet: \"\u{20BF}#\")) }.frame(height: 200)", nil, [], false),
        ]
        for c in cases {
            let pkg = try LoomPluginPackage(files: files(engine: c.engine, source: c.source, entries: c.entries, grants: c.grants, bot: c.bot))
            XCTAssertEqual(LoomPluginEngine.needs(pkg).map(\.version).max()?.description, c.expected, c.snippet)
            XCTAssertThrowsError(try LoomPluginEngine.check(pkg), c.snippet) {
                XCTAssertTrue($0.localizedDescription.contains(c.snippet), $0.localizedDescription)
            }
            XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: c.expected, source: c.source, entries: c.entries, grants: c.grants, bot: c.bot))), c.snippet)
        }

        let ordered = try LoomPluginPackage(files: files(source: """
        import bot
        import haptic
        state context = [:]
        state answer = nil
        on ping() { answer = await bot.call("ping") }
        on feedback() { haptic.tap("generic") }
        on composerInput(text) { answer = text }
        Text("Engine")
        """, entries: [
            ["id": "empty", "point": "emptyChat", "document": "main", "title": "Empty"],
            ["id": "page", "point": "page", "document": "main", "title": "Page", "keepInNavigation": true]
        ], grants: ["ui.page", "bot.call", "share", "payments", "socket:example.com"], bot: true))
        XCTAssertEqual(LoomPluginEngine.needs(ordered).map(\.version.description), ["1.1.0", "1.1.0", "1.4.0", "1.8.0", "1.9.0", "1.9.0", "1.3.0", "1.4.0", "1.6.0"])
    }

    func testTheCheckerGatesContinuousPhysicsAndDoubledLimits() throws {
        func refusal(_ source: String) -> String? {
            do {
                _ = try LoomPluginPackage(files: files(engine: "1.5.0", source: "import p2d\nstate context = [:]\n" + source))
                return nil
            } catch { return error.localizedDescription }
        }
        XCTAssertNil(refusal("on tick(dt) { }\nPhysics(continuous: true, camera: .follow(\"hero\"), world: [800, 600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic).id(\"hero\") }"))
        XCTAssertTrue(refusal("on tick(dt) { }\nPhysics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")?.contains("continuous: true") == true)
        XCTAssertTrue(refusal("Physics(continuous: true, hz: 120) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")?.contains("60") == true)
        let five = (0..<5).map { _ in "Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 20)" }.joined(separator: "\n")
        XCTAssertTrue(refusal("VStack {\n" + five + "\n}")?.contains("at most 4 Physics containers") == true)
        XCTAssertTrue(refusal("state n = range(3)\nVStack { for i in n key i { Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 20) } }")?.contains("for loops") == true)

        let items = Array(repeating: "Text(\"item\")", count: LoomPluginBudget.initial.nodes + 100).joined(separator: "\n")
        let source = "state context = [:]\nVStack {\n\(items)\n}"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.7.0", source: source)))
        let large = try LoomPluginPackage(files: files(engine: "1.8.0", source: source))
        XCTAssertEqual(large.budget, .doubled)
        let tooMany = Array(repeating: "Text(\"item\")", count: LoomPluginBudget.doubled.nodes + 1).joined(separator: "\n")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.8.0", source: "state context = [:]\nVStack {\n\(tooMany)\n}")))

        var padded = try files(engine: "1.7.0")
        padded["l10n/en.json"] = Data(("{\"Pad\":\"" + String(repeating: "x", count: 100 << 10) + "\"}").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: padded))
        padded["plugin.json"] = try files(engine: "1.8.0")["plugin.json"]
        XCTAssertNoThrow(try LoomPluginPackage(files: padded))
        padded["l10n/en.json"] = Data(("{\"Pad\":\"" + String(repeating: "x", count: 128 << 10) + "\"}").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: padded))

        var hashed = try files(engine: "1.7.0")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(hashed["plugin.json"])) as? JSON)
        manifest["assetHashes"] = Dictionary(uniqueKeysWithValues: (0..<65).map { ("assets/i\($0).png", String(repeating: "a", count: 64)) })
        hashed["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        XCTAssertThrowsError(try LoomPluginPackage(files: hashed))
        manifest["minimumEngineVersion"] = "1.8.0"
        hashed["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        XCTAssertThrowsError(try LoomPluginPackage(files: hashed)) { XCTAssertTrue($0.localizedDescription.contains("Asset integrity check failed")) }
    }
}
