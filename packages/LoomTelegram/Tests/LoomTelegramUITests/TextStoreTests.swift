import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

func hasGlyphs(_ l: CALayer) -> Bool { l.contents != nil || l.sublayers?.contains { $0 is LiveTextLayer && $0.contents != nil } == true }

final class TextStoreTests: WindowTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        var theme = LoomTheme.light
        theme.images = nil
        let view = try testView(source, context: plainContext(theme))
        return mountTestView(view, windows: &windows, sRGB: true)
    }

    private func isLive(_ l: CALayer) -> Bool { l.sublayers?.contains { $0 is LiveTextLayer } == true }
    private func changes(_ l: CALayer) throws -> Bool { try XCTUnwrap(l.value(forKey: "changesText") as? Bool) }

    func testSingleInkTextDrawsIntoItsOwnStore() throws {
        let view = try makeView("""
        Screen { VStack { Text("Lab Group 1").color(.secondary); Text("Lab Group 2").font(size: 14, weight: .medium) } }
        """)
        let t = glyphs(view)
        XCTAssertEqual(t.count, 2)
        for l in t {
            XCTAssertTrue(isLive(l))
            XCTAssertNil(l.contents)
            XCTAssertTrue(hasGlyphs(l))
        }
    }

    func testRepeatedTextSharesOneRaster() throws {
        let view = try makeView("""
        Screen { VStack { Text("last seen recently").color(.secondary); Text("last seen recently").color(.secondary); Text("last seen recently").color(.secondary) } }
        """)
        let t = glyphs(view)
        XCTAssertEqual(t.count, 3)
        XCTAssertEqual(t.filter(isLive).count, 1)
        let rasters = t.filter { !isLive($0) }.compactMap { $0.contents as AnyObject? }
        XCTAssertEqual(rasters.count, 2)
        XCTAssertTrue(try XCTUnwrap(rasters.first) === XCTUnwrap(rasters.dropFirst().first))
    }

    func testSeveralInksKeepTheRaster() throws {
        let view = try makeView("""
        Screen { Text("See [the link](https://t.me)").markdown() }
        """)
        let l = try XCTUnwrap(glyphs(view).first)
        XCTAssertFalse(isLive(l))
        XCTAssertNotNil(l.contents)
    }

    func testRecycledLayerReleasesItsClaimOnTheBox() throws {
        let view = try makeView("""
        state on = true
        Screen { VStack { if on { Text("Shared").id("a") }; Text("Shared").id("b") } }
        """)
        XCTAssertEqual(glyphs(view).filter(isLive).count, 1)
        view.setAndUpdate("on", .bool(false))
        let b = try XCTUnwrap(glyphs(view).first)
        XCTAssertTrue(hasGlyphs(b))
        view.setAndUpdate("on", .bool(true))
        let t = glyphs(view)
        XCTAssertEqual(t.count, 2)
        XCTAssertTrue(t.allSatisfy(hasGlyphs))
        XCTAssertEqual(t.filter(isLive).count, 1)
    }

    func testColourChangeRedrawsTheStore() throws {
        let view = try makeView("""
        state dim = false
        Screen { Text("Title").color(dim ? "secondary" : "text") }
        """)
        let l = try XCTUnwrap(glyphs(view).first)
        let live = try XCTUnwrap(l.sublayers?.first { $0 is LiveTextLayer } as? LiveTextLayer)
        XCTAssertEqual(live.color, LoomTheme.light.color(.token("text"), default: "text"))
        view.setAndUpdate("dim", .bool(true))
        XCTAssertEqual(live.color, LoomTheme.light.color(.token("secondary"), default: "text"))
    }

    func testTextThatKeepsChangingLeavesItsStoreForTheSharedRaster() throws {
        let view = try makeView("""
        state n = 0
        Screen { VStack { Text("Count \\(n)").id("c"); Text("Static label").id("s") } }
        """)
        TextRasterizer.shared.asyncEnabled = true
        defer { TextRasterizer.shared.asyncEnabled = false }
        let counter = try XCTUnwrap(view.attachmentLayers(id: "c").first)
        let label = try XCTUnwrap(view.attachmentLayers(id: "s").first)
        XCTAssertTrue(isLive(counter))
        view.setAndUpdate("n", .int(1))
        XCTAssertTrue(isLive(counter), "a text that changes once (a loaded value) keeps the A8 store")
        XCTAssertFalse(try changes(counter))
        view.setAndUpdate("n", .int(2))
        XCTAssertTrue(try changes(counter))
        XCTAssertFalse(isLive(counter), "a text that keeps changing draws through the raster cache, off the CA backing store")
        XCTAssertNotNil(counter.contents, "the raster lands in the same update, so the text never blinks empty")
        view.setAndUpdate("n", .int(3))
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
            view.setAndUpdate("n", .int(i))
        }
        let counter = try XCTUnwrap(view.attachmentLayers(id: "c").first)
        XCTAssertTrue(try changes(counter))
        view.setAndUpdate("shown", .bool(false))
        view.rustPage?.flushPendingSync()
        XCTAssertFalse(try changes(counter))
    }
}
