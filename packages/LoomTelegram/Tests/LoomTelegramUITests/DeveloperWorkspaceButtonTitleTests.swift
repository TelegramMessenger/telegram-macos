import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTelegram

final class DeveloperWorkspaceButtonTitleTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/developer.workspace.loom"), encoding: .utf8)
    }

    private func workspace() throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        let demo: Value = .record(["id": .string("counter"), "key": .string("/demos/counter"), "title": .string("Counter"), "summary": .string("A counter")])
        libraries.implementSource("loomdev.state") { _, _, update in
            update(.record([
                "templates": .list([]), "projects": .list([]), "diagnostics": .list([]), "issues": .list([]), "log": .list([]), "journal": .list([]),
                "notice": .string(""), "runError": .string(""),
                "demos": .record(["phase": .string("ready"), "stale": .bool(true), "source": .string("demos"), "sections": .list([.record(["section": .string("Basics"), "items": .list([demo])])])]),
                "project": .record([
                    "key": .string("/p/empty"), "name": .string("Empty"), "pluginID": .string("dev.empty"), "file": .string("documents/main.loom"),
                    "tree": .list([]), "phase": .string("stopped"), "access": .string("full"), "dirty": .bool(false), "grants": .list([]),
                    "entries": .list([]), "points": .list([]), "catalog": .list([]),
                ]),
            ]))
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 1280, height: 760), trust: .app)
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 1280, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        view.runtime.set("navigator", .string("demos"))
        view.updateNow()
        return view
    }

    private func composite(_ view: LoomView) throws -> NSBitmapImageRep {
        view.window?.displayIfNeeded()
        CATransaction.flush()
        let root = try XCTUnwrap(view.layer)
        let size = view.bounds.size
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        root.render(in: ctx)
        return NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
    }

    private func frame(_ id: String, in view: LoomView) throws -> CGRect {
        var match: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return view.absoluteFrame(try XCTUnwrap(match, id))
    }

    private func shades(_ rep: NSBitmapImageRep, in rect: CGRect, height: Int) -> Int {
        var seen = Set<UInt32>()
        let inner = rect.insetBy(dx: 4, dy: 3)
        for y in Int(inner.minY)..<Int(inner.maxY) {
            for x in Int(inner.minX)..<Int(inner.maxX) {
                guard let c = rep.colorAt(x: x, y: height - 1 - y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 7) << 6 | UInt32(c.greenComponent * 7) << 3 | UInt32(c.blueComponent * 7))
            }
        }
        return seen.count
    }

    func testTheWorkspaceHasNoButtonWhoseTitleMatchesItsFill() throws {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, warnings: { found.append($0) })
        XCTAssertEqual(found.filter { $0.message.contains("so the title is invisible") }.map(\.line), [])
    }

    func testTheUpdateDemosButtonShowsItsTitle() throws {
        let view = try workspace()
        let rep = try composite(view)
        let rect = try frame("updateDemos", in: view)
        XCTAssertGreaterThan(shades(rep, in: rect, height: Int(view.bounds.height)), 2, "the title's ink differs from what is behind it: \(rect)")
    }
}
