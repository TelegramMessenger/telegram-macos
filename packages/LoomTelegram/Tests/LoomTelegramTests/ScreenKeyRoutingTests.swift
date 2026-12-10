import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ScreenKeyRoutingTests: XCTestCase {
    static let hostBehaviour = [
        "LoomScreenController routes Up, Down, Left, Right and Tab to `on key(name)` as \"up\", \"down\", \"left\", \"right\" and \"tab\" at window priority .modal: testEveryKeyHandlerPassesTheRoutedNames",
        "LoomScreenController routes Command+0...9 to `on key(name)` as \"cmd0\"...\"cmd9\" at window priority .modal: testEveryKeyHandlerPassesTheRoutedNames",
        "LoomScreenController routes Command+R and Command+T to `on key(name)` as \"cmdR\" and \"cmdT\" at window priority .modal, installed only when the document has `on key` or `on fieldKey`: testEveryKeyHandlerPassesTheRoutedNames",
        "LoomModalController routes Escape to the top screen's `on key(name)` as \"escape\" while no page is pushed; when the handler calls ui.pass() the modal closes as before: testEveryKeyHandlerPassesTheRoutedNames",
        "a screen takes a routed key only by not calling ui.pass(); every other bundled handler passes it on, so arrows, Tab and Escape keep their legacy meaning there: testEveryKeyHandlerPassesTheRoutedNames, testTakingAKeyIsOptIn",
        "LoomScreenController passes Tab, Left and Right that `on key` doesn't take to a focused TimePicker field (.invokeNext at .modal, legacy TimePickerHost), also on screens without `on key`, when the document has key fields: testTimePickerScreensHaveKeyFieldsAndPassTheirKeys, TimePickerTests.testTheHostPassesTabAndArrowsToTheFocusedFieldOnly",
    ]

    static let routedNames = ["up", "down", "left", "right", "tab", "escape", "cmdR", "cmdT"] + (0...9).map { "cmd\($0)" }
    static let hostRouted: Set<String> = ["plugin.composer.embedded"]

    static let takers: [String: Set<String>] = [
        "app.date_picker": ["escape"],
        "audio.playerlist": ["left", "right"],
        "audio.profileplayer": ["left", "right"],
        "auth.signup": ["tab"],
        "avatar.editimage": ["escape"],
        "calendar.modal": ["left", "right"],
        "calendar.picker": ["left", "right"],
        "calendar.search": ["left", "right"],
        "instantPage.instantView": ["up", "down", "escape"],
        "peerinfo.media": ["tab"],
        "proxy.edit": ["tab"],
        "premium.features": ["left", "right"],
        "premium.status": ["escape"],
        "quick.switcher": Set(["up", "down", "tab"] + (1...9).map { "cmd\($0)" }),
        "share.modal": ["up", "down"],
        "stories.viewer": ["up", "down", "left", "right"],
        "wallet.collectible": ["left", "right"],
        "webapp.browser": Set(["cmdR", "cmdT"] + (0...9).map { "cmd\($0)" }),
        "widget.carousel": ["left", "right"],
        "widget.emptychat": ["left", "right"],
    ]

    private func packagesRoot() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root
    }

    private func keyScreens() throws -> [URL] {
        let root = packagesRoot()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            if url.lastPathComponent == ".build" || url.lastPathComponent == "Tests" {
                walker.skipDescendants()
                continue
            }
            guard url.pathExtension == "loom", url.deletingLastPathComponent().lastPathComponent == "Loom", url.path.contains("/Sources/") else { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            if source.contains("on key(") || source.contains("on fieldKey(") { found.append(url) }
        }
        return found.sorted { $0.path < $1.path }
    }

    private func runtime(_ source: String, file: URL? = nil, passes: @escaping () -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.pass") { _, _ in passes() }
        let modules = file.map { LoomScreenBuild.moduleFiles(root: $0.deletingLastPathComponent()) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: modules, sourceID: file?.path).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testTimePickerScreensHaveKeyFieldsAndPassTheirKeys() throws {
        let root = packagesRoot()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return XCTFail("no packages") }
        var withFields: [String] = []
        for case let url as URL in walker {
            if url.lastPathComponent == ".build" || url.lastPathComponent == "Tests" {
                walker.skipDescendants()
                continue
            }
            guard url.pathExtension == "loom", url.deletingLastPathComponent().lastPathComponent == "Loom", url.path.contains("/Sources/") else { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            guard source.contains("TimePicker(") else { continue }
            var passed = 0
            let runtime = try self.runtime(source, file: url, passes: { passed += 1 })
            guard runtime.document.hasKeyFields else { continue }
            let id = url.deletingPathExtension().lastPathComponent
            withFields.append(id)
            if runtime.document.handlers.contains(where: { $0.name == "key" }) {
                for name in ["tab", "left", "right"] {
                    let before = passed
                    XCTAssertTrue(runtime.handle("key", [.string(name)]), "\(id) key")
                    XCTAssertEqual(passed, before + 1, "\(id) takes \(name) from its time picker")
                }
            }
        }
        XCTAssertEqual(withFields.sorted(), ["app.date_picker", "app.time_range_picker", "calls.displayas"])
    }

    func testEveryKeyHandlerPassesTheRoutedNames() throws {
        let screens = try keyScreens()
        var checked = 0
        for url in screens {
            let id = url.deletingPathExtension().lastPathComponent
            let source = try String(contentsOf: url, encoding: .utf8)
            if ScreenKeyRoutingTests.hostRouted.contains(id) {
                XCTAssertTrue(source.contains("emit(\"pass\")"), "\(id) is hosted in a plain LoomView and passes keys through its host")
                continue
            }
            var passed = 0
            let runtime = try self.runtime(source, file: url, passes: { passed += 1 })
            let takesFieldKeys = runtime.document.handlers.contains { $0.name == "fieldKey" }
            let takesKeys = runtime.document.handlers.contains { $0.name == "key" }
            if takesKeys || takesFieldKeys { checked += 1 }
            let takes = ScreenKeyRoutingTests.takers[id] ?? []
            for name in ScreenKeyRoutingTests.routedNames where !takes.contains(name) {
                if takesFieldKeys {
                    let before = passed
                    XCTAssertTrue(runtime.handle("fieldKey", [.string(name), .string("field"), .bool(false)]), "\(id) fieldKey")
                    XCTAssertEqual(passed, before + 1, "\(id) fieldKey takes \(name)")
                }
                if takesKeys {
                    let before = passed
                    XCTAssertTrue(runtime.handle("key", [.string(name)]), "\(id) key")
                    XCTAssertEqual(passed, before + 1, "\(id) takes \(name)")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 18)
    }

    func testTakingAKeyIsOptIn() throws {
        var passed = 0
        var moved: [String] = []
        let source = """
        import ui
        state moves = []
        on key(name) {
            if name == "down" || name == "escape" { moves.append(name) } else { ui.pass() }
        }
        Text("x")
        """
        let runtime = try self.runtime(source, passes: { passed += 1 })
        XCTAssertTrue(runtime.handle("key", [.string("down")]))
        XCTAssertTrue(runtime.handle("key", [.string("escape")]))
        XCTAssertEqual(passed, 0)
        XCTAssertTrue(runtime.handle("key", [.string("up")]))
        XCTAssertTrue(runtime.handle("key", [.string("cmd1")]))
        XCTAssertEqual(passed, 2)
        _ = runtime.flush()
        if case let .list(items)? = runtime.value(of: "moves") { moved = items.map(\.text) }
        XCTAssertEqual(moved, ["down", "escape"])
    }
}
