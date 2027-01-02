#if os(macOS)
import Loom2D
@_spi(LoomTools) import Loom3D
import LoomAssetCore
@_spi(LoomTools) @testable import LoomUI
#endif
import LoomAssetWire
import XCTest
import LoomCompiler
import LoomCompilerServer
import LoomCompilerXPC
@testable import LoomCore
import PlatformServices
@testable import LoomWidgets

extension LoomCompilerClient {
    static func inProcess() -> LoomCompilerClient {
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in LoomCompileService.answer(request) }
        return LoomCompilerClient { service }
    }
}

final class LoomWidgetsTests: XCTestCase {
    private let compiler: LoomWidgetCompiler = {
        let client = LoomCompilerClient.inProcess()
        return LoomWidgetCompiler(compilePackage: { try LoomWidgetCompiler.compile($0, client: client) })
    }()

    private func compile(_ source: String) -> LoomWidgetCompiler.Outcome {
        compile(.single(source))
    }

    private func compile(_ package: LoomWidgetPackage) -> LoomWidgetCompiler.Outcome {
        let done = expectation(description: "compiled")
        var result: LoomWidgetCompiler.Outcome = .failed("none")
        compiler.document(package) { outcome in
            result = outcome
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    static let weather = """
    state city = "Nowhere"
    state response = ""
    state responseError = nil
    VStack(spacing: 8) {
        Text(city).id("city")
        Text(response).id("response")
        Button("Refresh") { emit("request", "refresh") }.id("refresh")
        Button("Ask") { emit("ask", "What about tomorrow?") }.id("ask")
    }
    """

    #if os(macOS)
    private func directView(_ document: Document, theme: LoomTheme = .light, frame: CGRect) throws -> LoomMacPageView {
        let page = LoomWidgetSession.makePage(document: document, state: [:], theme: theme, locale: "en", frame: frame)
        addTeardownBlock { withExtendedLifetime(page) {} }
        return try XCTUnwrap(page.platformView as? LoomMacPageView)
    }

    private func click(_ view: any LoomPageView, _ id: String) throws {
        let element = try XCTUnwrap(view.findTappable(id))
        let window = view.window ?? {
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.contentView = view
            return window
        }()
        let rect = view.rect(of: element)
        let location = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        view.mouseDown(with: down)
        view.mouseUp(with: up)
        view.updateNow()
    }
    #endif

    func testBytecodeAndOversizedPayloadsAreRejected() throws {
        let bytecode = try LoomCompiler.compile("Text(\"Loom\")").encoded()
        XCTAssertEqual(LoomWidgetPayload.parse(source: String(decoding: bytecode, as: UTF8.self), version: 1, stateJSON: nil), .failure(.bytecode))
        XCTAssertEqual(LoomWidgetPayload.parse(source: "Text(\"a\")", version: 2, stateJSON: nil), .failure(.unsupportedVersion(2)))
        XCTAssertEqual(LoomWidgetPayload.parse(source: String(repeating: "a", count: 65 * 1024), version: 1, stateJSON: nil), .failure(.tooLarge))
        XCTAssertEqual(LoomWidgetPayload.parse(source: "Text(\"a\")", version: 1, stateJSON: "{\"a\":\"" + String(repeating: "b", count: 17 * 1024) + "\"}"), .failure(.tooLarge))
        XCTAssertEqual(LoomWidgetPayload.parse(source: "Text(\"a\")", version: 1, stateJSON: "[1]"), .failure(.badState))
    }

    func testAWidgetThatBreaksItsRulesDoesNotOpen() throws {
        let document = try LoomCompiler.compile("Media(\"avatar:1\")")
        let page = LoomWidgetSession.makePage(document: document, state: [:], theme: .light, locale: "en", frame: .zero)
        XCTAssertNotNil(page.platformView.limitExceeded)
    }

    func testWidgetCannotCallAppOrAccountLibraries() throws {
        for source in [
            "import telegram\nstate c = nil from telegram.contacts.list()\nText(\"x\")",
            "import plugin\nButton(\"x\") { plugin.openChat(\"peer:0:1\") }",
            "import store\nButton(\"x\") { store.set(\"a\", 1) }",
            "import network\nButton(\"x\") { let r = await network.get(\"https://example.com\") }",
            "import account\nButton(\"Log out\") { account.logout() }",
            "import parts from \"./parts.loom\"\nText(\"x\")",
        ] {
            guard case .failed = compile(source) else {
                XCTFail("compiled: \(source)")
                continue
            }
        }
        let smuggled = try LoomCompiler.compile("import plugin\nButton(\"x\") { let ok = await plugin.openChat(\"peer:0:1\") }", libraries: LoomPluginLibraries.declarations(), trust: .user)
        let injected = LoomWidgetCompiler(compile: { _ in smuggled })
        let done = expectation(description: "validated")
        injected.document("x") { outcome in
            if case .ready = outcome { XCTFail("a document calling plugin functions must not run as a widget") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    #if os(macOS)
    func testWidgetMessageCompilesInTheServiceAndRenders() throws {
        let spec = try LoomWidgetPayload.parse(source: Self.weather, version: 1, stateJSON: #"{"city":"Berlin","unknown":1}"#) { input in
            let parsed = try LoomAssetJSONParser.parse(input, limits: .widgetState, requiresRecord: true)
            return try LoomAssetValuePayload.decode(LoomAssetValuePayload.encode(parsed, limits: .widgetState), limits: .widgetState)
        }.get()
        guard case let .ready(document) = compile(spec.source) else { return XCTFail("did not compile") }
        XCTAssertNotNil(compiler.cached(spec.source))

        var asked: [String] = []
        var requests: [String] = []
        let session = LoomWidgetSession(document: document, state: spec.state, theme: .light, locale: "en", canRequest: true,
                                        ask: { asked.append($0) }, request: { data, done in requests.append(data); done(.success("Sunny")) })
        let height = session.height(for: 320, fixed: 0)
        XCTAssertGreaterThanOrEqual(height, LoomWidgetSession.minimumHeight)
        let view = session.makeView(width: 320)
        view.frame = NSRect(x: 0, y: 0, width: 320, height: height)
        view.updateNow()
        XCTAssertEqual(view.element(withId: "city")?.style.text, "Berlin")

        try click(view, "refresh")
        XCTAssertEqual(requests, ["refresh"])
        XCTAssertEqual(view.element(withId: "response")?.style.text, "Sunny")

        try click(view, "ask")
        try click(view, "ask")
        XCTAssertEqual(asked, ["What about tomorrow?"], "one ask every 3 s")

        session.handle("ask", [.string("scripted")])
        session.handle("ask", [.string("/start")])
        session.handle("other", [.string("x")])
        XCTAssertEqual(asked, ["What about tomorrow?"])
    }

    func testBundledGamesPlayThroughWidgetXPC() throws {
        var folder = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { folder.deleteLastPathComponent() }
        folder.appendPathComponent("tools/agent-harness/Sources/LoomWidgetKit/Resources/Examples")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: folder.path), "tools/agent-harness is the Dictator submodule: run git submodule update --init --recursive -- tools/agent-harness")
        for name in ["platformer", "arcade", "beacon"] {
            let source = try String(contentsOf: folder.appendingPathComponent(name + ".loom"))
            let position = name == "platformer" ? "\non placeScout() { p2d.place(\"scout\", 115, 128) }" : ""
            guard case let .ready(document) = compile(source + position) else { return XCTFail(name) }
            let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false, ask: { _ in }, request: { _, _ in })
            let view = try directView(document, frame: CGRect(x: 0, y: 0, width: 360, height: session.height(for: 360, fixed: 0)))
            view.updateNow()
            XCTAssertEqual(view.runtime.trust, .untrusted)
            if name == "beacon" {
                let clock = view.frameClock ?? LoomFrameClock(view: view)
                view.frameClock = clock
                clock.drive(period: 1.0 / 30, from: Date().timeIntervalSince1970)
                for _ in 0..<12 { clock.advanceManual(to: clock.frameTarget + 1.0 / 30); view.updateNow() }
                XCTAssertGreaterThan(view.runtime.value(of: "angle")?.asDouble ?? 0, 32)
                view.runtime.set("angle", .int(0))
                try click(view, "lock")
                XCTAssertEqual(view.runtime.value(of: "locks"), .int(1))
            } else {
                let start = Date().timeIntervalSince1970
                if name == "platformer" {
                    let scout = try XCTUnwrap(view.element(withId: "scout")).style.id
                    let right = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2))
                    let jump = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
                    for i in 1...15 { _ = view.display.advance(to: start + Double(i) / 30) }
                    var standing = try XCTUnwrap(view.runtime.request([.string("bodyDisplacement"), .string(scout)], observing: true))
                    view.routeGameKey(right, down: true)
                    view.routeGameKey(jump, down: true)
                    for i in 16...20 { _ = view.display.advance(to: start + Double(i) / 30) }
                    var jumping = try XCTUnwrap(view.runtime.request([.string("bodyDisplacement"), .string(scout)], observing: true))
                    XCTAssertGreaterThan(try XCTUnwrap(jumping.double()), try XCTUnwrap(standing.double()) + 4)
                    XCTAssertLessThan(try XCTUnwrap(jumping.double()), try XCTUnwrap(standing.double()) - 4)
                    view.routeGameKey(right, down: false)
                    view.routeGameKey(jump, down: false)
                    view.dispatch("placeScout")
                    for i in 21...26 { _ = view.display.advance(to: start + Double(i) / 30); view.updateNow() }
                    XCTAssertEqual(view.runtime.value(of: "score"), .int(1))
                } else {
                    try click(view, "drop")
                    XCTAssertEqual(view.runtime.value(of: "pearls"), .int(4))
                    for i in 1...240 where view.runtime.value(of: "falling") == .bool(true) {
                        _ = view.display.advance(to: start + Double(i) / 30)
                        view.updateNow()
                    }
                    XCTAssertGreaterThan(view.runtime.value(of: "score")?.asInt ?? 0, 0)
                }
            }
        }
    }
    #endif

    func testGameProfileAdmissionAndUnsafeAssets() {
        let cards = String(repeating: "Rect()\n", count: 300)
        guard case .ready = compile("VStack {\n" + cards + "}") else { return XCTFail("game profile should allow 300 nodes") }
        for source in [
            "VStack {\n" + String(repeating: "Rect()\n", count: 1025) + "}",
            #"Particles("smoke.sks")"#,
            #"Particles(engine: "spritekit")"#,
            #"Particles(birthRate: 10, size: 128)"#,
            #"VStack { for i in range(4) key i { Particles(birthRate: 5) } }"#,
            "spritesheet s(image: \"external.png\", frame: 8, clips: [\"idle\": [\"frames\": [0]]])\nSprite(\"s\")",
            #"Scene3D { Model("ship.glb") }"#,
            #"Rect().shader("aurora")"#,
            #"Media("avatar:1")"#
        ] {
            guard case .failed = compile(source) else { XCTFail(String(source.prefix(30))); continue }
        }
        guard case .ready = compile("Physics { Circle().body(.dynamic)\nParticles(birthRate: 10, lifetime: 1) }") else { return XCTFail("procedural particles") }
    }

    #if os(macOS)
    func testNestedGameObjectsRespectTheLiveElementCap() {
        let source = #"ScrollView { List { for i in range(100) key i { HStack { for j in range(100) key j { Circle() } } } } }"#
        guard case let .ready(document) = compile(source) else { return XCTFail("nested rows") }
        let page = LoomWidgetSession.makePage(document: document, state: [:], theme: .light, locale: "en", frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        let runtime = page.platformView.runtime
        XCTAssertNotNil(runtime.exceeded)
        XCTAssertLessThanOrEqual(runtime.liveElements, LoomWidgetProfile.maximumElements)
    }

    func testMixedScenePausesAndResumesItsSource() {
        let source = """
        import time
        import g3d
        state count = 0 from time.tick(1000)
        on inspect() { count = g3d.position("box")[0] }
        ZStack { Scene3D(background: "#203040") { Mesh(.box).position([2, 0, 0]).id("box") }; Physics { Circle().body(.dynamic) }; Text(count) }
        """
        guard case let .ready(document) = compile(source) else { return XCTFail("mixed game") }
        let view = try directView(document, frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        XCTAssertNotNil(view.runtime.request([.string("physicsStats")], observing: true))
        view.handle("inspect")
        XCTAssertEqual(view.runtime.value(of: "count")?.asDouble, 2)
        XCTAssertEqual(view.runtime.activeSubscriptions, 0)
        view.setPlaybackActive(true)
        XCTAssertEqual(view.runtime.activeSubscriptions, 1)
        view.runtime.set("count", .int(9))
        view.setPlaybackActive(false)
        XCTAssertEqual(view.runtime.activeSubscriptions, 0)
        view.setPlaybackActive(true)
        XCTAssertEqual(view.runtime.value(of: "count"), .int(9))
    }

    func testRequestsNeedANamedWidget() throws {
        guard case let .ready(document) = compile(Self.weather) else { return XCTFail("did not compile") }
        var requests = 0
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false,
                                        ask: { _ in }, request: { _, done in requests += 1; done(.success("x")) })
        let view = session.makeView(width: 320)
        view.frame = NSRect(x: 0, y: 0, width: 320, height: session.height(for: 320, fixed: 0))
        view.updateNow()
        try click(view, "refresh")
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(view.runtime.value(of: LoomWidgetSession.responseErrorSlot), .string("notAllowed"))
    }
    #endif

    static let pearlDrop: [String: String] = [
        "documents/main.loom": #"""
        import hud from "./parts/hud.loom"
        import rules from "./parts/rules.loom"
        import p2d
        state pearls = 5
        state score = 0
        state falling = false
        state aim = 96
        on fixedTick(dt) {
            if !falling && pearls > 0 { aim = 105 + sin(p2d.time() * 1.8) * 84 }
        }
        func launch() {
            if !falling && pearls > 0 {
                falling = true
                pearls -= 1
                p2d.place("pearl", aim, 18)
                p2d.velocity("pearl", 5, 36)
            }
        }
        on key(code, down) { if code == "space" && down { launch() } }
        on sensor(zone, other) {
            if other == "pearl" && falling {
                score += rules.points(zone)
                falling = false
                p2d.burst(zone == "middle" ? 110 : aim, 153, 12, 100)
            }
        }
        VStack(spacing: 7) {
            hud.Header(score: score)
            Physics(gravity: [0, 520], tickHz: 15) {
                for i in range(25) key i {
                    Circle().fill(rules.peg).frame(width: 8, height: 8).offset(x: rules.pegX(i), y: rules.pegY(i)).body(.static, shape: .circle, restitution: 0.56)
                }
                for i in range(3) key i {
                    Rect().fill(i == 1 ? "#68c4ab" : "#437d80").frame(width: 70, height: 14).cornerRadius(4).offset(x: i * 72, y: 166).body(.sensor).id(i == 1 ? "middle" : "side\(i)")
                }
                if falling {
                    Circle().fill("#fff2cf").frame(width: 12, height: 12).offset(x: aim, y: 12).body(.dynamic, shape: .circle, restitution: 0.35).id("pearl")
                } else if pearls > 0 {
                    Circle().fill("#fff2cf").frame(width: 12, height: 12).offset(x: aim, y: 12)
                }
            }.frame(width: 216, height: 184).background("#173b43").cornerRadius(10).clip()
            hud.Footer(pearls: pearls, falling: falling, launch: launch)
        }.padding(10).fillWidth()
        """#,
        "documents/parts/hud.loom": #"""
        component Header(score = 0) {
            HStack { Text("Pearl Drop").font(size: 19, weight: .bold); Spacer(); Text("\(score) pts").font(.headline).color(.secondary).id("score") }
        }
        component Footer(pearls = 0, falling = false, launch = nil) {
            HStack {
                Text("\(pearls) pearls left").font(.caption).id("left")
                Spacer()
                Text("Space drops a pearl").font(.caption).color(.secondary)
            }
        }
        """#,
        "documents/parts/rules.loom": #"""
        let peg = "#e29c77"
        func points(zone) = zone == "middle" ? 3 : 1
        func pegX(i) = 23 + (i % 5) * 38 + (floor(i / 5) % 2) * 17
        func pegY(i) = 40 + floor(i / 5) * 22
        """#
    ]

    #if os(macOS)
    func testMultiFilePackageCompilesInTheServiceAndRendersWithoutGrants() throws {
        let package = try XCTUnwrap(LoomWidgetPackage(entry: "documents/main.loom", files: Self.pearlDrop))
        XCTAssertFalse(package.isSingleFile)
        XCTAssertNotEqual(package.key, package.source)
        let spec = try LoomWidgetPayload.parse(package: package, version: 1, stateJSON: nil) { _ in .record([:]) }.get()
        guard case let .ready(document) = compile(spec.package) else { return XCTFail("the package did not compile") }
        XCTAssertNotNil(compiler.cached(spec.key))
        XCTAssertNil(LoomWidgetProfile.libraries.violation(document, trust: .untrusted))
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false, ask: { _ in }, request: { _, done in done(.failure(.notAllowed)) })
        let view = session.makeView(width: 360)
        view.frame.size.height = session.height(for: 360, fixed: 0)
        view.updateNow()
        XCTAssertEqual(view.runtime.trust, .untrusted)
        XCTAssertEqual(view.element(withId: "score")?.style.text, "0 pts")
        XCTAssertEqual(view.element(withId: "left")?.style.text, "5 pearls left")
        XCTAssertEqual(Set(try XCTUnwrap(view.runtime.libraries).libraries.keys).intersection(["telegram", "store", "network", "plugin", "audio"]), [])
        session.handle("request", [.string("refresh")])
        XCTAssertEqual(view.runtime.value(of: LoomWidgetSession.responseErrorSlot), nil)
    }
    #endif

    func testPackageModulesStayInsideTheSandbox() throws {
        let base = Self.pearlDrop
        for (path, text) in [
            ("documents/parts/hud.loom", "import store\ncomponent Header(score = 0) { Button(\"x\") { store.set(\"k\", score) } }\ncomponent Footer(pearls = 0, falling = false, launch = nil) { Text(\"y\") }"),
            ("documents/parts/rules.loom", "import telegram\nlet peg = \"#fff\"\nfunc points(zone) = 1\nfunc pegX(i) = i\nfunc pegY(i) = i\nfunc chats() = telegram.chats.unreadPeerIds(folder: \"root\")"),
            ("documents/main.loom", "import x from \"../../secrets.loom\"\nText(\"x\")"),
            ("documents/main.loom", "import x from \"./missing.loom\"\nText(\"x\")")
        ] {
            var files = base
            files[path] = text
            let package = try XCTUnwrap(LoomWidgetPackage(entry: "documents/main.loom", files: files))
            guard case .failed = compile(package) else { XCTFail(text); continue }
        }
        XCTAssertNil(LoomWidgetPackage(entry: "documents/main.loom", files: ["documents/main.loom": "Text(\"a\")", "plugin.json": "{}"]))
        XCTAssertNil(LoomWidgetPackage(entry: "documents/main.loom", files: ["documents/main.loom": "Text(\"a\")", "documents/../x.loom": "let a = 1"]))
        XCTAssertNil(LoomWidgetPackage(entry: "documents/other.loom", files: ["documents/main.loom": "Text(\"a\")"]))
        var many: [String: String] = ["documents/main.loom": "Text(\"a\")"]
        for i in 0..<LoomWidgetProfile.maximumPackageDocuments { many["documents/m\(i).loom"] = "let a\(i) = 1" }
        XCTAssertNil(LoomWidgetPackage(entry: "documents/main.loom", files: many))
        XCTAssertEqual(LoomWidgetPayload.parse(entry: "documents/main.loom", files: many, version: 1, stateJSON: nil), .failure(.badPackage))
        let big = String(repeating: "let a = 1\n", count: 6000)
        var heavy: [String: String] = ["documents/main.loom": "Text(\"a\")"]
        for i in 0..<5 { heavy["documents/m\(i).loom"] = big }
        let heavyPackage = try XCTUnwrap(LoomWidgetPackage(entry: "documents/main.loom", files: heavy))
        XCTAssertEqual(LoomWidgetPayload.parse(package: heavyPackage, version: 1, stateJSON: nil, parseState: { _ in .record([:]) }), .failure(.tooLarge))
        let bytecode = try XCTUnwrap(LoomWidgetPackage(entry: "documents/main.loom", files: ["documents/main.loom": "Text(\"a\")", "documents/b.loom": String(decoding: Document.magic, as: UTF8.self) + "x"]))
        XCTAssertEqual(LoomWidgetPayload.parse(package: bytecode, version: 1, stateJSON: nil, parseState: { _ in .record([:]) }), .failure(.bytecode))
    }

    func testOldWidgetMessagesStillRenderAsSingleDocumentPackages() throws {
        let spec = try LoomWidgetPayload.parse(source: Self.weather, version: 1, stateJSON: nil) { _ in .record([:]) }.get()
        XCTAssertTrue(spec.package.isSingleFile)
        XCTAssertEqual(spec.key, Self.weather, "layout and compile caches keep the old source key")
        XCTAssertEqual(spec.package.entry, LoomWidgetPackage.singleEntry)
        guard case let .ready(document) = compile(Self.weather) else { return XCTFail("did not compile") }
        XCTAssertNotNil(compiler.cached(Self.weather))
        let legacy = LoomWidgetCompiler(compile: { _ in document })
        let done = expectation(description: "legacy")
        legacy.document(.single(Self.weather)) { outcome in
            if case .ready = outcome { done.fulfill() }
        }
        wait(for: [done], timeout: 5)
        #if os(macOS)
        let view = LoomWidgetSession(document: document, state: ["city": .string("Paris")], theme: .dark, locale: "en", canRequest: true, ask: { _ in }, request: { _, _ in }).makeView(width: 320)
        XCTAssertEqual(view.element(withId: "city")?.style.text, "Paris")
        #endif
    }

    #if os(macOS)
    func testExampleGamesRenderAsBubbles() throws {
        guard let directory = ProcessInfo.processInfo.environment["BUBBLE_SHOTS"] else { throw XCTSkip("set BUBBLE_SHOTS to a folder to save the renders") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        var folder = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { folder.deleteLastPathComponent() }
        folder.appendPathComponent("tools/agent-harness/Sources/LoomWidgetKit/Resources/Examples")
        var packages: [(String, LoomWidgetPackage)] = [("pearl-drop-project", try XCTUnwrap(LoomWidgetPackage(entry: "documents/main.loom", files: Self.pearlDrop)))]
        for name in ["platformer", "arcade", "beacon", "tictactoe"] {
            packages.append((name, .single(try String(contentsOf: folder.appendingPathComponent(name + ".loom")))))
        }
        for (name, package) in packages {
            guard case let .ready(document) = compile(package) else { XCTFail(name); continue }
            for dark in [false, true] {
                let theme: LoomTheme = dark ? .dark : .light
                let session = LoomWidgetSession(document: document, state: [:], theme: theme, locale: "en", canRequest: false, ask: { _ in }, request: { _, _ in })
                let height = session.height(for: 360, fixed: 0)
                let png = try XCTUnwrap(LoomPlatformView.withSoftwareSnapshot { () -> Data? in
                    let view = try self.directView(document, theme: theme, frame: NSRect(x: 0, y: 0, width: 360, height: height))
                    view.setPlaybackActive(true)
                    let start = Date().timeIntervalSince1970
                    if document.uses(.physics, .game, .scene3d) { for i in 1...20 { _ = view.display.advance(to: start + Double(i) / 30) } }
                    view.updateNow()
                    defer { view.setPlaybackActive(false) }
                    return view.snapshotPNG(scale: 2)
                }, name)
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(dark ? "night" : "day").png"))
            }
        }
    }
    #endif
}
