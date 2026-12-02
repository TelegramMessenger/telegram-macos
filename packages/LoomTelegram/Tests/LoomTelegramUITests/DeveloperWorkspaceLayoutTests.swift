import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTelegram

final class DeveloperWorkspaceLayoutTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func row(_ path: String, depth: Int, kind: String = "file", current: Bool = false) -> Value {
        .record(["kind": .string(kind), "id": .string(kind + ":" + path), "path": .string(path), "name": .string(String(path.split(separator: "/").last ?? "")),
                 "depth": .int(depth), "icon": .string(kind == "group" ? "folder.fill" : "doc"), "current": .bool(current)])
    }

    private func workspace(navigatorTopInset: CGFloat, width: CGFloat = 1280, demo: Bool = false, assistant: Bool = false) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/developer.workspace.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let tree: [Value] = [row("plugin.json", depth: 1), row("documents", depth: 1, kind: "group"), row("documents/main.loom", depth: 2, current: true),
                             row("tests", depth: 1, kind: "group"), row("tests/main.mock.json", depth: 2), row("tests/main.test.loom", depth: 2)]
        libraries.implementSource("loomdev.state") { _, _, update in
            update(.record([
                "templates": .list([]), "projects": .list([]), "diagnostics": .list([]), "issues": .list([]), "log": .list([]), "journal": .list([]),
                "notice": .string(""), "runError": .string(""),
                "preview": .record(["available": .bool(demo), "error": .string(""), "blocked": .string(""), "state": .list([]), "events": .list([]), "tree": .list([])]),
                "project": demo ? .record([
                    "key": .string("demo:json"), "kind": .string("demo"), "kindTitle": .string("Demo · read-only"), "name": .string("JSON, dates and types"),
                    "pluginID": .string("JSON"), "file": .string("documents/main.loom"), "readOnly": .bool(true),
                    "tree": .list(tree), "phase": .string("stopped"), "access": .string("full"), "dirty": .bool(false), "grants": .list([]),
                    "entries": .list([]), "points": .list([]), "catalog": .list([]),
                ]) : .record([
                    "key": .string("/p/empty"), "name": .string("Empty"), "pluginID": .string("dev.empty"), "file": .string("documents/main.loom"),
                    "tree": .list(tree), "phase": .string("stopped"), "access": .string("full"), "dirty": .bool(false), "grants": .list([]),
                    "entries": .list([]), "points": .list([]), "catalog": .list([]),
                ]),
            ]))
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let table = NSDictionary(contentsOf: root.deletingLastPathComponent().appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")) as? [String: String] ?? [:]
        var context = LoomUIContext(theme: .light, localize: { table[$0] ?? $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, initialState: ["assistantOpen": .bool(assistant)], frame: NSRect(x: 0, y: 0, width: width, height: 760), trust: .app)
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: width, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        view.setScrollInsets(top: navigatorTopInset, bottom: 0)
        view.updateNow()
        return view
    }

    private func frame(_ id: String, in view: LoomView) throws -> CGRect {
        var match: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return view.absoluteFrame(try XCTUnwrap(match, id))
    }

    func testTheFirstNavigatorRowSitsRightUnderTheModeBarEvenWithAHostInset() throws {
        for inset in [CGFloat(0), 52] {
            let view = try workspace(navigatorTopInset: inset)
            let modes = try frame("navigatorModes", in: view)
            let rootRow = try frame("projectRoot", in: view)
            XCTAssertEqual(rootRow.minY - modes.maxY, 4, accuracy: 1.5, "inset \(inset): modes \(modes), root \(rootRow)")
        }
    }

    func testTreeRowsShareOneWidthAndIndentOnlyByDepth() throws {
        let view = try workspace(navigatorTopInset: 52)
        let rootRow = try frame("projectRoot", in: view)
        let rows = try ["file:plugin.json", "group:documents", "file:documents/main.loom", "group:tests", "file:tests/main.mock.json", "file:tests/main.test.loom"].map { try frame($0, in: view) }
        for row in rows {
            XCTAssertEqual(row.minX, rootRow.minX, accuracy: 0.5)
            XCTAssertEqual(row.width, rootRow.width, accuracy: 0.5)
        }
        let navigator = try frame("navigator", in: view)
        XCTAssertEqual(navigator.minX, 8, accuracy: 0.5)
        XCTAssertEqual(rootRow.minX - navigator.minX, 6, accuracy: 0.5)
    }

    func testNothingOverflowsOrWrapsAtTheNarrowWidths() throws {
        for width in [CGFloat(900), 1280] {
            for assistant in [false, true] {
                let view = try workspace(navigatorTopInset: 0, width: width, demo: true, assistant: assistant)
                for id in ["navigator", "editorPanel", "previewPanel", "debugArea"] {
                    XCTAssertNotNil(try? frame(id, in: view), "\(id) at \(width)")
                }
                var overflow: [String] = []
                var wrapped: [String] = []
                view.runtime.root.forEachDescendant { element in
                    let rect = view.absoluteFrame(element)
                    guard rect.width > 0, rect.height > 0 else { return }
                    var parent = element.layoutParent
                    while let current = parent, !current.kind.isScroll { parent = current.layoutParent }
                    if parent != nil, element.kind != .scroll { return }
                    if rect.maxX > width + 0.5 { overflow.append("\(element.style.id ?? String(describing: element.kind)) \(rect)") }
                    let text = element.style.text
                    if element.kind == .text, text.count > 2, rect.width < 14, rect.height > 24 {
                        wrapped.append("\(text) \(rect)")
                    }
                }
                XCTAssertEqual(overflow, [], "overflow at \(width), assistant \(assistant)")
                XCTAssertEqual(wrapped, [], "per-character wrapping at \(width), assistant \(assistant)")
                let groups = try ["navigatorGroup", "runGroup", "scheme", "status", "addGroup", "assistantToggle", "panelGroup"].map { try frame($0, in: view) }
                for (index, group) in groups.enumerated() {
                    XCTAssertLessThanOrEqual(group.maxX, width, "group \(index) at \(width)")
                    if index > 0 { XCTAssertGreaterThanOrEqual(group.minX, groups[index - 1].maxX - 0.5, "groups \(index - 1) and \(index) overlap at \(width)") }
                }
                for id in ["scope:all", "scope:errors", "scope:state"] {
                    let tab = try frame(id, in: view)
                    XCTAssertGreaterThan(tab.width, 24, "\(id) at \(width)")
                    XCTAssertLessThan(tab.height, 24, "\(id) at \(width)")
                }
                let editor = try frame("editorPanel", in: view)
                XCTAssertGreaterThan(editor.width, 200, "editor at \(width)")
                if assistant {
                    let overlay = try frame("inspector", in: view)
                    XCTAssertEqual(overlay.maxX, width - 8, accuracy: 0.5)
                    XCTAssertEqual(overlay.width, 380, accuracy: 0.5)
                    XCTAssertEqual(try frame("previewPanel", in: view).width, try frame("previewPanel", in: try workspace(navigatorTopInset: 0, width: width, demo: true)).width, accuracy: 0.5)
                }
            }
        }
    }
}
