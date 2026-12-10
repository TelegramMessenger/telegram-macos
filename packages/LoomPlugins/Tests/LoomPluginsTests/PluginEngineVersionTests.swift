import AppKit
import LoomStore
import XCTest
@testable import LoomPlugins

final class PluginEngineVersionTests: XCTestCase {
    private typealias JSON = [String: Any]

    private func files(engine: String = "1.0.0", version: String = "1.0.0", source: String = "state context = [:]\nText(\"Hi\")",
                       entries: [JSON]? = nil, grants: [String] = [], bot: Bool = false) throws -> [String: Data] {
        var manifest: JSON = [
            "format": 1, "id": "org.example.engine", "name": "Engine", "version": version, "author": "Tests",
            "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Needed for the test"] },
            "extensions": entries ?? [["id": "settings", "point": "settings", "document": "main", "title": "Engine"]]
        ]
        if bot {
            manifest["bot"] = ["username": "terminal_farm_game", "origin": "https://app1.tgcloud.ai", "key": String(repeating: "ab", count: 16)]
        }
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-engine-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testTheHistoryEndsAtTheCurrentEngine() {
        let versions = LoomPluginEngine.history.map(\.version)
        XCTAssertEqual(versions, versions.sorted())
        XCTAssertEqual(versions.first, .initial)
        XCTAssertEqual(versions.last, .current)
        XCTAssertEqual(LoomPluginVersion.current.description, "1.9.0")
    }

    func testANewerEngineIsRefusedWithUpdateTelegram() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(engine: LoomPluginVersion.current.description)))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.10.0"))) { error in
            XCTAssertEqual(error as? LoomPluginEngineTooOld, LoomPluginEngineTooOld(required: try! LoomPluginVersion("1.10.0"), engine: .current))
            XCTAssertTrue(error.localizedDescription.hasPrefix("Update Telegram to use this plugin"))
        }
        let future = try files(engine: "2.0.0", entries: [["id": "holo", "point": "hologram", "document": "main", "title": "Holo"]])
        XCTAssertThrowsError(try LoomPluginPackage(files: future), "a future extension point still reads as a newer engine") { error in
            XCTAssertTrue(error is LoomPluginEngineTooOld)
        }
        let manifest = try LoomPluginPackage(files: files(engine: "1.3.0")).manifest
        XCTAssertThrowsError(try manifest.validate(engine: try LoomPluginVersion("1.2.0"))) { error in
            XCTAssertEqual((error as? LoomPluginEngineTooOld)?.engine.description, "1.2.0")
        }
    }

    func testAnUpdateThatNeedsANewerEngineKeepsTheInstalledVersion() throws {
        _ = NSApplication.shared
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(LoomPluginPackage(files: files())), consent: [])
        XCTAssertThrowsError(try registry.prepare(LoomPluginPackage(files: files(engine: "9.0.0", version: "2.0.0"))))
        XCTAssertEqual(registry.record("org.example.engine")?.manifest.version.description, "1.0.0")
    }

    func testCheckFindsTheVersionAPackageNeeds() throws {
        let plain = try LoomPluginPackage(files: files())
        XCTAssertEqual(LoomPluginEngine.required(plain), .initial)
        XCTAssertNoThrow(try LoomPluginEngine.check(plain))

        let empty = try LoomPluginPackage(files: files(entries: [["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]], grants: ["ui.page"]))
        XCTAssertEqual(LoomPluginEngine.required(empty).description, "1.1.0")

        let physics = try LoomPluginPackage(files: files(source: """
        import p2d
        state context = [:]
        on burst() { p2d.burst(10, 10, 4, 100, ["secondary"]) }
        Physics(gravity: [0, 2600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }
        """))
        XCTAssertEqual(LoomPluginEngine.required(physics).description, "1.2.0")

        let composer = try LoomPluginPackage(files: files(source: "state context = [:]\nstate line = \"\"\non composerInput(text) { line = text }\nText(line)"))
        XCTAssertEqual(LoomPluginEngine.required(composer).description, "1.3.0")

        let bot = try LoomPluginPackage(files: files(engine: "1.2.0", source: "import bot\nstate context = [:]\nstate answer = nil\non ping() { answer = await bot.call(\"ping\") }\nText(\"x\")",
                                                     entries: [["id": "pane", "point": "emptyChat", "document": "main", "title": "Pane"]],
                                                     grants: ["ui.page", "bot.call"], bot: true))
        XCTAssertEqual(LoomPluginEngine.required(bot), LoomPluginEngine.bot)
        XCTAssertThrowsError(try LoomPluginEngine.check(bot)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("minimumEngineVersion is 1.2.0"), text)
            XCTAssertTrue(text.contains("bot.call in main (1.4.0)"), text)
            XCTAssertTrue(text.contains("an emptyChat entry (1.1.0)") == false, "features the declared version covers are not listed: \(text)")
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.4.0\""), text)
        }
        let declared = try LoomPluginPackage(files: files(engine: "1.4.0", source: "import bot\nstate context = [:]\nText(\"x\")", grants: ["bot.call"], bot: true))
        XCTAssertNoThrow(try LoomPluginEngine.check(declared))
    }

    func testGamesNeedEngineOneFive() throws {
        let page: [JSON] = [["id": "page", "point": "page", "document": "main", "title": "Farm"]]
        let continuous = try LoomPluginPackage(files: files(source: """
        import p2d
        state context = [:]
        on tick(dt) { }
        on walk() { p2d.steer("cow", 200, 100, 60) }
        Physics(continuous: true, gravity: [0, 0]) { Rectangle().frame(width: 10, height: 10).body(.dynamic).id("cow") }
        """, entries: page, grants: ["ui.page"]))
        XCTAssertEqual(LoomPluginEngine.required(continuous), LoomPluginEngine.games)
        XCTAssertThrowsError(try LoomPluginEngine.check(continuous)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("Physics(continuous: true) in main (1.5.0)"), text)
            XCTAssertTrue(text.contains("p2d.steer in main (1.5.0)"), text)
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.5.0\""), text)
        }
        let two = try LoomPluginPackage(files: files(source: """
        import p2d
        state context = [:]
        VStack {
            Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 40)
            Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 40)
        }
        """))
        XCTAssertEqual(LoomPluginEngine.required(two), LoomPluginEngine.games)
        let oneShot = try LoomPluginPackage(files: files(source: "import p2d\nstate context = [:]\nPhysics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }"))
        XCTAssertEqual(LoomPluginEngine.required(oneShot), LoomPluginEngine.effects)
    }

    func testHapticsNeedEngineOneSix() throws {
        let source = "import haptic\nstate context = [:]\non harvest() { haptic.tap(\"generic\") }\non combo() { haptic.pattern([\"generic\", 60, \"levelChange\"]) }\nText(\"x\")"
        let haptic = try LoomPluginPackage(files: files(engine: "1.5.0", source: source))
        XCTAssertEqual(LoomPluginEngine.required(haptic), LoomPluginEngine.haptics)
        XCTAssertEqual(LoomPluginEngine.haptics.description, "1.6.0")
        XCTAssertThrowsError(try LoomPluginEngine.check(haptic)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("haptic in main (1.6.0)"), text)
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.6.0\""), text)
        }
        XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.6.0", source: source))))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.6.0", source: "state context = [:]\non x() { haptic.vibrate() }\nText(\"x\")")),
                             "an unknown haptic function doesn't compile")
    }

    func testCharacterRigsAndReadableAsciiNeedEngineOneEight() throws {
        XCTAssertEqual(LoomPluginEngine.characters.description, "1.8.0")
        let cases: [(String, String)] = [
            ("Model(\"farmer.glb\").footIK([\"foot_L\", \"foot_R\"])", ".footIK"),
            ("Model(\"farmer.glb\").lookAt(target: \"dog\")", ".lookAt"),
            ("Model(\"farmer.glb\").springBones([\"scarf_1\", \"scarf_2\"])", ".springBones"),
            ("Model(\"farmer.glb\").locomotion(walk: \"walk\", idle: \"idle\")", ".locomotion"),
            ("Model(\"farmer.glb\").play(\"idle\").mix(\"blink\", additive: true)", "additive .mix"),
            ("Model(\"farmer.glb\").ascii(.hero)", ".ascii(.hero)"),
            ("Mesh(.box).ascii(.standard, exposure: 0.85)", ".ascii(exposure:) on a 3D node"),
            ("Mesh(.box).ascii(.standard, fill: 0.6)", ".ascii(fill:) on a 3D node"),
            ("Mesh(.box).ascii(.standard, edges: false)", ".ascii(edges:) on a 3D node"),
            ("Model(\"farmer.glb\").ascii(.hero, detail: 2)", ".ascii(detail:) on a 3D node"),
            ("Model(\"farmer.glb\").ascii(.hero, tint: \"#f2efe6\", tintMix: 0.7)", ".ascii(tint:) on a 3D node"),
            ("Model(\"farmer.glb\").position([x, 0, 0]).ascii(.hero)", ".ascii(.hero)"),
            ("Model(\"farmer.glb\").position([x, 0, 0]).lookAt(target: [x, 1, 2])", ".lookAt"),
            ("Model(\"crops.glb\").part(\"crop.tomato.ripe\")", "Model .part"),
            ("Mesh(.box).material(.glyphs(\"#a08060\", alphabet: \"stone\"))", ".material(.glyphs)"),
            ("Model(\"farmer.glb\").position([x, 0, 0]).material(.glyphs(x > 0 ? \"#ffffff\" : \"#808080\", alphabet: \"cloth\"))", ".material(.glyphs)"),
            ("GlyphGrass(area: [10, 10], density: 8)", "GlyphGrass"),
            ("Mesh(.box).position([x, 0, 0]).sway(push: [\"hero\"], kick: x)", ".sway"),
            ("Particles3D(count: 200, velocity: [0, -x, 0], glyphs: \"|\")", "Particles3D"),
            ("Model(\"farmer.glb\").meshes(hide: x > 0 ? [\"wear.*\"] : [], show: [\"wear.legs.hakama\"])", "Model .meshes"),
            ("Mesh(.plane).position([x, 0, 0]).material(.water(\"#06121c\", ripples: [\"hero\"]))", ".material(.water)"),
            ("Model(\"crops.glb\").position([x, 0, 0]).part(x > 0 ? \"crop.corn.ripe\" : \"crop.seed\")", "Model .part"),
        ]
        for (node, feature) in cases {
            let source = "state context = [:]\nstate x = 1.0\nScene3D(background: \"#101420\") { \(node) }.frame(height: 200)"
            let package = try LoomPluginPackage(files: files(engine: "1.7.0", source: source, grants: ["assets.3d"]))
            XCTAssertEqual(LoomPluginEngine.required(package), LoomPluginEngine.characters, node)
            XCTAssertThrowsError(try LoomPluginEngine.check(package), node) { error in
                let text = error.localizedDescription
                XCTAssertTrue(text.contains("\(feature) in main (1.8.0)"), text)
                XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.8.0\""), text)
            }
            XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.8.0", source: source, grants: ["assets.3d"]))), node)
        }
        for scene in [".ascii(crisp: true)", ".ascii(cell: [6, 10], levels: 6)", ".ascii(quiet: 0.7)", ".ascii(cell: [6, 10], outline: \"#fff4dc\", groundDim: 0.5)", ".ascii(on, aerial: level)"] {
            let source = "state context = [:]\nstate on = true\nstate level = 0.5\nScene3D(background: \"#101420\") { Mesh(.box) }\(scene).frame(height: 200)"
            let package = try LoomPluginPackage(files: files(engine: "1.7.0", source: source, grants: ["assets.3d"]))
            XCTAssertEqual(LoomPluginEngine.required(package), LoomPluginEngine.characters, scene)
        }
        for scene in ["Scene3D(background: \"#101420\", cloudShadows: [\"coverage\": level]) { Mesh(.box) }", "Scene3D(background: \"#101420\", wetness: level, gust: 2) { Mesh(.box) }", "Scene3D(background: \"#101420\") { Mesh(.box) }.hoverPaused(level > 0)", "Scene3D(background: \"#101420\", shadowStrength: 0.9) { Mesh(.box) }", "Scene3D(camera: .perspective(position: [level, 4, 8]), shadowAmbient: level, contactShadows: false) { Mesh(.box) }", "Scene3D(background: \"#101420\", vignette: 0.4) { Mesh(.box) }", "Scene3D(camera: .perspective(position: [level, 4, 8]), vignette: level) { Mesh(.box) }", "Scene3D(background: \"#101420\", tiltShift: [0.55, 0.12, 6]) { Mesh(.box) }", "Scene3D(camera: .perspective(position: [level, 4, 8]), tiltShift: [level, 0.1, 4]) { Mesh(.box) }"] {
            let source = "state context = [:]\nstate level = 0.5\n\(scene).frame(height: 200)"
            XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.7.0", source: source))), LoomPluginEngine.characters, scene)
        }
        let asciiVignette = "state context = [:]\nstate on = true\nScene3D(camera: .perspective(position: [0, 4, 8]), background: \"#101420\") { Mesh(.box) }.ascii(on, vignette: 0.3).frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.7.0", source: asciiVignette))), LoomPluginEngine.asciiScenes, ".ascii(vignette:) stays 1.7.0")
        let timed = "import g3d\nstate context = [:]\nstate t = 0.0\non tick(dt) { t = g3d.time() }\nScene3D(background: \"#101420\") { Mesh(.box) }.frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.7.0", source: timed))), LoomPluginEngine.characters, "g3d.time")
        for (body, feature) in [
            ("import g3d\nstate route = []\non tap3d(id, x, y, z) { route = g3d.path(\"farm\", [0, 0], [x, z], 0.3) ?? [] }\nScene3D(background: \"#101420\") { Mesh(.box) }", "g3d.path"),
            ("import g3d\nstate ok = false\non tap3d(id, x, y, z) { ok = g3d.reachable(\"farm\", [0, 0], [x, z]) ?? false }\nScene3D(background: \"#101420\") { Mesh(.box) }", "g3d.reachable"),
            ("import g3d\nstate spot = []\non tap3d(id, x, y, z) { spot = g3d.nearestFree(\"farm\", [x, z], 0.3) ?? [] }\nScene3D(background: \"#101420\") { Mesh(.box) }", "g3d.nearestFree"),
            ("Scene3D(background: \"#101420\") { NavGrid(\"farm\", size: [20, 20], blocked: [[0, 0, 1]]) }", "NavGrid"),
            ("state layout = [[0, 0, 2, 1, 90]]\nScene3D(background: \"#101420\") { NavGrid(\"farm\", origin: [-10, -10], size: [20, 20], blocked: layout) }", "NavGrid"),
        ] {
            let source = "state context = [:]\n\(body).frame(height: 200)"
            XCTAssertThrowsError(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.7.0", source: source))), feature) { error in
                XCTAssertTrue(error.localizedDescription.contains("\(feature) in main (1.8.0)"), error.localizedDescription)
            }
            XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.8.0", source: source))), feature)
        }
        let hovered = "state context = [:]\nstate h = \"\"\non hover3d(id, x, y, z) { h = id }\nScene3D(background: \"#101420\") { Mesh(.box).hoverable(false) }.frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.7.0", source: hovered))), LoomPluginEngine.characters, "on hover3d")
        let old = "state context = [:]\nScene3D(background: \"#101420\") { Model(\"farmer.glb\").play(\"walk\").mix(\"run\", weight: 0.5).ascii(.plain) }.ascii(cell: [6, 10], hueShift: 0.3).frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.7.0", source: old, grants: ["assets.3d"]))), LoomPluginEngine.asciiScenes, "1.7.0 features stay at 1.7.0")
    }

    func testRenderLimitsNeedEngineOneNine() throws {
        let colours = "state context = [:]\nScene3D(background: \"#101420\") { Model(\"farmer.glb\").materialColors([\"hood\": \"#111111\"]) }.frame(height: 200)"
        let colourPackage = try LoomPluginPackage(files: files(engine: "1.8.0", source: colours, grants: ["assets.3d"]))
        XCTAssertEqual(LoomPluginEngine.required(colourPackage), LoomPluginEngine.renderLimits)
        XCTAssertEqual(LoomPluginEngine.renderLimits.description, "1.9.0")
        XCTAssertThrowsError(try LoomPluginEngine.check(colourPackage)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("in main (1.9.0)"), text)
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.9.0\""), text)
        }
        XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.9.0", source: colours, grants: ["assets.3d"]))))
        let unicode = "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box).material(.glyphs(\"#ffffff\", alphabet: \"\u{20BF}#\")) }.frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.8.0", source: unicode))), LoomPluginEngine.renderLimits)
        let ascii = "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box).material(.glyphs(\"#ffffff\", alphabet: \"$#\")) }.frame(height: 200)"
        XCTAssertNotEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.8.0", source: ascii))), LoomPluginEngine.renderLimits)
        let systems = (0 ..< 17).map { "Particles3D(count: 4, at: [\($0), 0, 0], glyphs: \"*\")" }.joined(separator: "\n")
        let particles = "state context = [:]\nScene3D(background: \"#101420\") {\n\(systems)\n}.frame(height: 200)"
        XCTAssertNotEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.8.0", source: particles))), LoomPluginEngine.renderLimits, "older apps draw the first 16 systems")
    }

    func testAsciiScenesNeedEngineOneSeven() throws {
        let literal = "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box).ascii(.glow) }.ascii(cell: [6, 10], hueShift: 0.3).frame(height: 200)"
        let package = try LoomPluginPackage(files: files(engine: "1.6.0", source: literal))
        XCTAssertEqual(LoomPluginEngine.required(package), LoomPluginEngine.asciiScenes)
        XCTAssertEqual(LoomPluginEngine.asciiScenes.description, "1.7.0")
        XCTAssertThrowsError(try LoomPluginEngine.check(package)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("Scene3D .ascii in main (1.7.0)"), text)
            XCTAssertTrue(text.contains("\"minimumEngineVersion\": \"1.7.0\""), text)
        }
        XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.7.0", source: literal))))
        let stateful = "state context = [:]\nstate on = true\nstate cell = 8\nScene3D(background: \"#101420\") { Mesh(.box) }.ascii(on, cell: [cell, cell * 2]).frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.6.0", source: stateful))), LoomPluginEngine.asciiScenes)
        let style = "state context = [:]\nstate kind = \"water\"\nScene3D(background: \"#101420\") { Mesh(.box).ascii(kind) }.frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.6.0", source: style))), LoomPluginEngine.asciiScenes)
        let plain = "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box) }.frame(height: 200)"
        XCTAssertEqual(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.0.0", source: plain))), .initial)
    }

    func testTheCheckerGatesContinuousPhysics() throws {
        func refusal(_ source: String) -> String? {
            do {
                _ = try LoomPluginPackage(files: files(engine: "1.5.0", source: "import p2d\nstate context = [:]\n" + source))
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        XCTAssertNil(refusal("on tick(dt) { }\nPhysics(continuous: true, camera: .follow(\"hero\"), world: [800, 600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic).id(\"hero\") }"))
        XCTAssertTrue(refusal("on tick(dt) { }\nPhysics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")?.contains("continuous: true") == true)
        XCTAssertTrue(refusal("Physics(world: [800, 600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")?.contains("continuous: true") == true)
        XCTAssertTrue(refusal("Physics(continuous: true, hz: 120) { Rectangle().frame(width: 10, height: 10).body(.dynamic) }")?.contains("60") == true)
        let five = (0..<5).map { _ in "Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 20)" }.joined(separator: "\n")
        XCTAssertTrue(refusal("VStack {\n" + five + "\n}")?.contains("at most 4 Physics containers") == true)
        XCTAssertTrue(refusal("state n = range(3)\nVStack { for i in n key i { Physics { Rectangle().frame(width: 10, height: 10).body(.dynamic) }.frame(height: 20) } }")?.contains("for loops") == true)
    }

    func testSeveralScenesInOnePageNeedEngineOneEight() throws {
        let one = "state context = [:]\nScene3D(background: \"#101420\") { Mesh(.box) }.frame(height: 100)"
        XCTAssertLessThan(LoomPluginEngine.required(try LoomPluginPackage(files: files(engine: "1.0.0", source: one))), LoomPluginEngine.characters)
        for source in ["state context = [:]\nVStack {\nScene3D(background: \"#101420\") { Mesh(.box) }.frame(height: 100)\nScene3D(background: \"#000000\") { Mesh(.box) }.frame(height: 60)\n}",
                       "state context = [:]\nstate tools = [1, 2]\nVStack { for t in tools key t { Scene3D(background: \"#000000\") { Mesh(.box) }.frame(height: 40) } }"] {
            let package = try LoomPluginPackage(files: files(engine: "1.7.0", source: source))
            XCTAssertEqual(LoomPluginEngine.required(package), LoomPluginEngine.characters, source)
            XCTAssertThrowsError(try LoomPluginEngine.check(package)) { error in
                XCTAssertTrue(error.localizedDescription.contains("several Scene3D views"), error.localizedDescription)
            }
            XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.8.0", source: source))))
        }
    }

    func testTwiceThePackageAndDocumentLimitsNeedEngineOneEight() throws {
        let items = Array(repeating: "Text(\"item\")", count: LoomPluginBudget.initial.nodes + 100).joined(separator: "\n")
        let source = "state context = [:]\nVStack {\n\(items)\n}"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.7.0", source: source))) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("nodes (limit 1024)"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("\"minimumEngineVersion\": \"1.8.0\""), error.localizedDescription)
        }
        let large = try LoomPluginPackage(files: files(engine: "1.8.0", source: source))
        XCTAssertEqual(large.budget, .doubled)
        XCTAssertEqual(LoomPluginEngine.required(large), LoomPluginEngine.characters)
        XCTAssertNoThrow(try LoomPluginEngine.check(large))
        XCTAssertTrue(large.budgetSummary["main"]?.contains("/2048 exprs=") == true, large.budgetSummary["main"] ?? "")
        let tooMany = Array(repeating: "Text(\"item\")", count: LoomPluginBudget.doubled.nodes + 1).joined(separator: "\n")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(engine: "1.8.0", source: "state context = [:]\nVStack {\n\(tooMany)\n}"))) { error in
            XCTAssertFalse(error.localizedDescription.contains("minimumEngineVersion"), error.localizedDescription)
        }

        var padded = try files(engine: "1.7.0")
        padded["l10n/en.json"] = Data(("{\"Pad\":\"" + String(repeating: "x", count: 100 << 10) + "\"}").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: padded)) { error in
            XCTAssertTrue(error.localizedDescription.contains("l10n/en.json is"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("\"minimumEngineVersion\": \"1.8.0\""), error.localizedDescription)
        }
        padded["plugin.json"] = try files(engine: "1.8.0")["plugin.json"]
        let split = try LoomPluginPackage(files: padded)
        XCTAssertEqual(split.localizedTable(locale: Locale(identifier: "en"))["Pad"]?.utf8.count, 100 << 10)
        XCTAssertEqual(LoomPluginEngine.required(split), LoomPluginEngine.characters)
        XCTAssertNoThrow(try LoomPluginEngine.check(split))
        padded["l10n/en.json"] = Data(("{\"Pad\":\"" + String(repeating: "x", count: 128 << 10) + "\"}").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: padded)) { error in
            guard case LoomPluginError.budget = error else { return XCTFail("\(error)") }
        }

        var hashed = try files(engine: "1.7.0")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(hashed["plugin.json"])) as? JSON)
        manifest["assetHashes"] = Dictionary(uniqueKeysWithValues: (0..<65).map { ("assets/i\($0).png", String(repeating: "a", count: 64)) })
        hashed["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        XCTAssertThrowsError(try LoomPluginPackage(files: hashed)) { error in
            XCTAssertTrue(error.localizedDescription.contains("assetHashes has 65 entries (limit 64) before engine 1.8.0"), error.localizedDescription)
        }
        manifest["minimumEngineVersion"] = "1.8.0"
        hashed["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)
        XCTAssertThrowsError(try LoomPluginPackage(files: hashed)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Asset integrity check failed"), error.localizedDescription)
        }
    }
}
