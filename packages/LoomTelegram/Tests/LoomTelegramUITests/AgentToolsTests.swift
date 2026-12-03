import AppKit
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class AgentToolsTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    var root: URL!
    var tools: LoomAgentTools!

    let screen = """
    state on = false
    state count = 0
    VStack(spacing: 8) {
        Text("Counter \\(count)").id("label")
        Button("Add") { count += 1; emit("added", count) }
        Toggle("Switch", isOn: $on)
        Rect().frame(width: 40, height: 40).fill("#ff0000")
    }.padding(16)
    """

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-agent-\(UUID().uuidString)")
        let bundledDir = root.appendingPathComponent("bundle")
        try? FileManager.default.createDirectory(at: bundledDir, withIntermediateDirectories: true)
        let url = bundledDir.appendingPathComponent("demo.counter.loom")
        try? screen.write(to: url, atomically: true, encoding: .utf8)
        let host = LoomDirectoryHost(bundled: { ["demo.counter": url] }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: LoomPrelude.telegram, vocabulary: .init(colors: ["accent"]), context: { LoomUIContext(theme: .light, localize: { $0 }) }, themes: { [("Day", .light), ("Night", .dark)] }, strings: { ["Archive.Title": "Archive", "Settings.Title": "Settings"] })
        tools = LoomAgentTools(host: host)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testDocsStringsAndScreens() {
        XCTAssertEqual(tools.call("loom_docs", [:])["topics"] as? [String], LoomDocs.topics)
        XCTAssertTrue((tools.call("loom_docs", ["topic": "reference"])["text"] as? String)?.contains("## Theme colour tokens") ?? false)
        XCTAssertEqual(tools.call("loom_docs", ["topic": "nope"])["ok"] as? Bool, false)
        let strings = tools.call("loom_strings", ["query": "archive"])["strings"] as? [[String: String]]
        XCTAssertEqual(strings?.first?["key"], "Archive.Title")
        let screens = tools.call("loom_list_screens", [:])["screens"] as? [[String: String]]
        XCTAssertEqual(screens?.first?["origin"], "bundled")
        let read = tools.call("loom_read_screen", ["id": "demo.counter"])
        XCTAssertEqual((read["contract"] as? [[String: Any]])?.map { $0["name"] as? String }, ["on", "count"])
    }

    func testCheckReportsErrorsAndContract() {
        let bad = tools.call("loom_check", ["source": "VStack {\n  Foo()\n}"])
        let errors = bad["errors"] as? [[String: Any]]
        XCTAssertEqual(errors?.first?["line"] as? Int, 2)
        let dropped = tools.call("loom_check", ["source": "state on = true\nText(\"x\")", "id": "demo.counter"])
        XCTAssertEqual(dropped["contract"] as? String, "missing state: count")
        let installed = tools.call("loom_write_screen", ["id": "demo.counter", "source": "state on = true\nText(\"x\")"])
        XCTAssertEqual(installed["installed"] as? Bool, false)
    }

    func testRenderTapsAndCapturesPixels() throws {
        let result = tools.call("loom_render", ["id": "demo.counter", "width": 300, "height": 200, "actions": [["tap": "Add"], ["tap": "Add"], ["tap": "Switch"]]])
        XCTAssertEqual(result["ok"] as? Bool, true, "\(result)")
        let state = try XCTUnwrap(result["state"] as? [String: Any])
        XCTAssertEqual(state["count"] as? Int, 2)
        XCTAssertEqual(state["on"] as? Bool, true)
        XCTAssertEqual((result["events"] as? [[String: Any]])?.count, 2)
        let tree = try XCTUnwrap(result["tree"] as? [[String: Any]])
        XCTAssertTrue(tree.contains { ($0["text"] as? String) == "Counter 2" })
        let png = try XCTUnwrap(result["png"] as? String)
        let image = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: png))))
        XCTAssertEqual(image.pixelsWide, 600)
        let rect = try XCTUnwrap(tree.first { ($0["kind"] as? String) == "rect" }?["frame"] as? [Int])
        let red = image.colorAt(x: (rect[0] + 20) * 2, y: (rect[1] + 20) * 2)
        XCTAssertGreaterThan(red?.redComponent ?? 0, 0.9)
        XCTAssertLessThan(red?.greenComponent ?? 1, 0.1)
        let label = try XCTUnwrap(tree.first { ($0["id"] as? String) == "label" }?["frame"] as? [Int])
        var dark = 0
        for x in stride(from: label[0] * 2, to: (label[0] + label[2]) * 2, by: 1) {
            for y in stride(from: label[1] * 2, to: (label[1] + label[3]) * 2, by: 2) where (image.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.5 { dark += 1 }
        }
        XCTAssertGreaterThan(dark, 20, "text should be drawn")
    }

    func testComponentsLibraryFeedsOverrides() {
        XCTAssertEqual(tools.call("loom_write_components", ["source": "component Badge(n) { Text(\"#\\(n)\").padding(4) }"])["written"] as? [String], ["Badge"])
        let source = "state on = false\nstate count = 0\nBadge(n: count)"
        XCTAssertEqual(tools.call("loom_write_screen", ["id": "demo.counter", "source": source])["installed"] as? Bool, true)
        let host = tools.host as! LoomDirectoryHost
        let (doc, origin) = host.resolver.resolve(id: "demo.counter", bundled: host.bundledDocument(of: "demo.counter")!)
        if case .override = origin {} else { XCTFail("\(origin)") }
        XCTAssertEqual(doc.state.map { $0.name }, ["on", "count"])
        XCTAssertEqual(tools.call("loom_revert_screen", ["id": "demo.counter"])["ok"] as? Bool, true)
        XCTAssertEqual(host.screens().first?.origin, "bundled")
    }

    func testDocumentModulesResolveForBundledAndOverrideScreens() throws {
        let bundled = root.appendingPathComponent("bundle/demo.counter.loom")
        let overrides = root.appendingPathComponent("overrides")
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        let source = """
        import parts from "./parts.loom"
        state on = false
        state count = 0
        parts.Label()
        """
        try source.write(to: bundled, atomically: true, encoding: .utf8)
        try "component Label { Text(\"Bundled module\") }".write(to: bundled.deletingLastPathComponent().appendingPathComponent("parts.loom"), atomically: true, encoding: .utf8)
        try "component Label { Text(\"Override module\") }".write(to: overrides.appendingPathComponent("parts.loom"), atomically: true, encoding: .utf8)

        func renderedText() throws -> [String] {
            let render = tools.call("loom_render", ["id": "demo.counter"])
            return try XCTUnwrap(render["tree"] as? [[String: Any]], "\(render)").compactMap { $0["text"] as? String }
        }

        XCTAssertTrue(try renderedText().contains("Bundled module"))
        let check = tools.call("loom_check", ["source": source, "id": "demo.counter"])
        XCTAssertNil(check["errors"], "\(check)")
        XCTAssertNil(check["contract"], "\(check)")
        let write = tools.call("loom_write_screen", ["id": "demo.counter", "source": source])
        XCTAssertEqual(write["installed"] as? Bool, true, "\(write)")
        XCTAssertTrue(try renderedText().contains("Override module"))
    }
}

final class AgentToolsHardeningTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    func makeTools() -> (LoomAgentTools, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-hard-\(UUID().uuidString)")
        let bundled = root.appendingPathComponent("bundle/demo.screen.loom")
        try? FileManager.default.createDirectory(at: bundled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "state x = 1\nText(\"\\(x)\")".write(to: bundled, atomically: true, encoding: .utf8)
        let host = LoomDirectoryHost(bundled: { ["demo.screen": bundled] }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: nil, context: { LoomUIContext(theme: .light, localize: { $0 }) })
        return (LoomAgentTools(host: host), root)
    }

    func testHugeFramesInfinitiesAndCanvasSizesNeverCrash() throws {
        let (tools, root) = makeTools()
        defer { try? FileManager.default.removeItem(at: root) }
        let huge = tools.call("loom_render", ["source": "ScrollView { VStack { Rect().frame(width: 10, height: 100000000000000000000.0) } }", "width": 30000, "height": 30000])
        XCTAssertEqual(huge["ok"] as? Bool, true, "\(huge)")
        XCTAssertEqual(huge["width"] as? CGFloat, 4096)
        let inf = tools.callJSON("loom_render", "{\"source\":\"state x = 100000000000000000000.0\\nButton(\\\"go\\\") { x = x * x * x * x * x * x * x * x * x * x * x * x * x * x * x * x }\",\"actions\":[{\"tap\":\"go\"}]}")
        XCTAssertTrue(inf.contains("\"x\" : \"infinity\""), inf)
    }

    func testScreenIdsCannotEscapeTheOverrideFolder() throws {
        let (tools, root) = makeTools()
        defer { try? FileManager.default.removeItem(at: root) }
        let victim = root.appendingPathComponent("victim.loom")
        try "Text(\"secret\")".write(to: victim, atomically: true, encoding: .utf8)
        for id in ["../victim", "../../victim", "components", "demo.screen.default", "/etc/passwd", "a/b", ".hidden", ""] {
            XCTAssertEqual(tools.call("loom_revert_screen", ["id": id])["ok"] as? Bool, false, id)
            XCTAssertEqual(tools.call("loom_read_screen", ["id": id])["ok"] as? Bool, false, id)
            XCTAssertEqual(tools.call("loom_render", ["id": id])["ok"] as? Bool, false, id)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path))
        XCTAssertEqual(tools.call("loom_read_screen", ["id": "demo.screen"])["ok"] as? Bool, true)
    }

    func testEditorRefusesToSaveCodeThatDoesNotCompile() {
        var saved: [String] = []
        let config = LoomEditorConfiguration(title: "t", source: "Text(\"a\")", context: LoomUIContext(theme: .light, localize: { $0 }), save: { saved.append($0) })
        let editor = LoomEditorView(config)
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { window.close() }
        editor.select(NSRange(location: (editor.source as NSString).length, length: 0))
        editor.type("\nFoo()")
        editor.saveForTesting()
        XCTAssertEqual(saved, [])
    }

    func testCompletionStaysQuietInCommentsAfterEmojiAndCRLFLinesCount() {
        let data = LoomCompletionData(prelude: LoomPrelude.telegram)
        let src = "Text(\"👍👍👍\") // co"
        XCTAssertEqual(LoomCompletion.complete(src, cursor: (src as NSString).length, data: data).items.count, 0)
        let crlf = "VStack {\r\n  // note\r\n  Foo()\r\n}"
        XCTAssertEqual(LoomSyntax.diagnose(crlf, prelude: nil)?.line, 3)
    }
}
