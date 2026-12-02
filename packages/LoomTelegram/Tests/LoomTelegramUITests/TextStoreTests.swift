import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class TextStoreTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        var theme = LoomTheme.light
        theme.images = nil
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        windows.append(window)
        window.contentView = view
        view.updateNow()
        return view
    }

    private func texts(_ view: LoomView) -> [TextLayer] {
        var found: [TextLayer] = []
        view.runtime.root.forEachDescendant { e in if e.kind == .text, let l = e.renderObject as? TextLayer { found.append(l) } }
        return found
    }

    private func isLive(_ l: TextLayer) -> Bool { l.sublayers?.contains { $0 is LiveTextLayer } == true }

    func testSingleInkTextDrawsIntoItsOwnStore() throws {
        let view = try makeView("""
        Screen { VStack { Text("Lab Group 1").color(.secondary); Text("Lab Group 2").font(size: 14, weight: .medium) } }
        """)
        let t = texts(view)
        XCTAssertEqual(t.count, 2)
        for l in t {
            XCTAssertTrue(isLive(l))
            XCTAssertNil(l.contents)
            XCTAssertTrue(l.hasGlyphs)
        }
    }

    func testRepeatedTextSharesOneRaster() throws {
        let view = try makeView("""
        Screen { VStack { Text("last seen recently").color(.secondary); Text("last seen recently").color(.secondary); Text("last seen recently").color(.secondary) } }
        """)
        let t = texts(view)
        XCTAssertEqual(t.count, 3)
        XCTAssertEqual(t.filter(isLive).count, 1)
        let rasters = t.filter { !isLive($0) }.compactMap { $0.contents as AnyObject? }
        XCTAssertEqual(rasters.count, 2)
        XCTAssertTrue(rasters[0] === rasters[1])
    }

    func testSeveralInksKeepTheRaster() throws {
        let view = try makeView("""
        Screen { Text("See [the link](https://t.me)").markdown() }
        """)
        let l = try XCTUnwrap(texts(view).first)
        XCTAssertFalse(isLive(l))
        XCTAssertNotNil(l.contents)
    }

    func testRecycledLayerReleasesItsClaimOnTheBox() throws {
        let view = try makeView("""
        state on = true
        Screen { VStack { if on { Text("Shared").id("a") }; Text("Shared").id("b") } }
        """)
        XCTAssertEqual(texts(view).filter(isLive).count, 1)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let b = try XCTUnwrap(texts(view).first)
        XCTAssertTrue(b.hasGlyphs)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let t = texts(view)
        XCTAssertEqual(t.count, 2)
        XCTAssertTrue(t.allSatisfy { $0.hasGlyphs })
        XCTAssertEqual(t.filter(isLive).count, 1)
    }

    func testColourChangeRedrawsTheStore() throws {
        let view = try makeView("""
        state dim = false
        Screen { Text("Title").color(dim ? "secondary" : "text") }
        """)
        let l = try XCTUnwrap(texts(view).first)
        let live = try XCTUnwrap(l.sublayers?.first { $0 is LiveTextLayer } as? LiveTextLayer)
        XCTAssertEqual(live.color, LoomTheme.light.color(.token("text"), default: "text"))
        view.runtime.set("dim", .bool(true))
        view.updateNow()
        XCTAssertEqual(live.color, LoomTheme.light.color(.token("secondary"), default: "text"))
    }

    func testTextThatKeepsChangingLeavesItsStoreForTheSharedRaster() throws {
        let view = try makeView("""
        state n = 0
        Screen { VStack { Text("Count \\(n)").id("c"); Text("Static label").id("s") } }
        """)
        TextRasterizer.shared.asyncEnabled = true
        defer { TextRasterizer.shared.asyncEnabled = false }
        let counter = try XCTUnwrap(view.element(id: "c")?.renderObject as? TextLayer)
        let label = try XCTUnwrap(view.element(id: "s")?.renderObject as? TextLayer)
        XCTAssertTrue(isLive(counter))
        view.runtime.set("n", .int(1))
        view.updateNow()
        XCTAssertTrue(isLive(counter), "a text that changes once (a loaded value) keeps the A8 store")
        XCTAssertFalse(counter.changesText)
        view.runtime.set("n", .int(2))
        view.updateNow()
        XCTAssertTrue(counter.changesText)
        XCTAssertFalse(isLive(counter), "a text that keeps changing draws through the raster cache, off the CA backing store")
        XCTAssertNotNil(counter.contents, "the raster lands in the same update, so the text never blinks empty")
        view.runtime.set("n", .int(3))
        view.updateNow()
        XCTAssertFalse(isLive(counter))
        XCTAssertNotNil(counter.contents)
        XCTAssertTrue(isLive(label), "unchanged text stays in its store")
    }

    func testARecycledLayerStartsOverInItsStore() throws {
        let view = try makeView("""
        state n = 0
        state shown = true
        Screen { VStack { if shown { Text("Count \\(n)").id("c") } } }
        """)
        for i in 1...3 {
            view.runtime.set("n", .int(i))
            view.updateNow()
        }
        let counter = try XCTUnwrap(view.element(id: "c")?.renderObject as? TextLayer)
        XCTAssertTrue(counter.changesText)
        counter.reset()
        XCTAssertFalse(counter.changesText)
    }
}
