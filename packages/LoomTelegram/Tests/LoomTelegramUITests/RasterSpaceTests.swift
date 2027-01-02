import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
import LoomTelegram

final class RasterSpaceTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        TextLayer.drawsIntoStores = false
    }

    override func tearDown() {
        TextLayer.drawsIntoStores = true
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static func icon(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: LoomRasterSpace.sRGB, components: [r, g, b, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        return ctx.makeImage()!
    }

    private func makeView(_ source: String, space: NSColorSpace? = .displayP3) throws -> any LoomPageView {
        var theme = LoomTheme.light
        let orange = RasterSpaceTests.icon(1, 149 / 255, 0)
        let grey = RasterSpaceTests.icon(0.5, 0.5, 0.5)
        theme.images = { $0 == "icon.orange" ? orange : $0 == "icon.grey" ? grey : nil }
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomPlatformView.openPage(document: try Document(data: doc.encoded()), context: .init(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 300), rendersInitially: false)
        return mountTestView(view, windows: &windows, space: space, adoptingBacking: true)
    }

    func testTextIsRasterisedInTheWindowColourSpace() throws {
        let view = try makeView("Screen { Text(\"Grey text\").color(.secondary) }", space: .displayP3)
        let text = try XCTUnwrap(glyphs(view).first)
        XCTAssertTrue(LoomRasterSpace.of(view.window) == CGColorSpace(name: CGColorSpace.displayP3)!)
        let image = try XCTUnwrap(text.contents.map { $0 as! CGImage })
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(image.bitsPerComponent, 8)
    }

    func testColourSpaceChangeRerendersText() throws {
        let view = try makeView("Screen { Text(\"Grey text\").color(.secondary) }", space: .sRGB)
        let text = try XCTUnwrap(glyphs(view).first)
        XCTAssertEqual(text.contents.flatMap { ($0 as! CGImage).colorSpace?.name }, CGColorSpace.sRGB)
        view.window?.colorSpace = .displayP3
        view.viewDidChangeBackingProperties()
        view.updateNow()
        let layer = try XCTUnwrap(glyphs(view).first)
        XCTAssertEqual(layer.contents.flatMap { ($0 as! CGImage).colorSpace?.name }, CGColorSpace.displayP3)
    }

    func testRowAndPlainIconsKeepTheirSRGBColours() throws {
        let view = try makeView("Screen { Card { Row(id: \"a\") { RowIcon(name: \"icon.orange\"); RowIcon(name: \"icon.grey\"); Image(\"icon.orange\") } }; HStack { Image(\"icon.orange\") }.id(\"outside\") }", space: .displayP3)
        let images = paintLayers(view, "a") + paintLayers(view, "outside")
        let names = ["icon.orange", "icon.grey", "icon.orange", "icon.orange"]
        XCTAssertEqual(LoomRasterSpace.of(view.window).name, CGColorSpace.displayP3)
        XCTAssertEqual(images.count, names.count)
        for (layer, name) in zip(images, names) {
            let image = try XCTUnwrap(layer.contents.map { $0 as! CGImage })
            XCTAssertEqual(image.bitsPerComponent, 8)
            XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
            let source = try XCTUnwrap(view.theme.images?(name))
            XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, try XCTUnwrap(source.dataProvider?.data) as Data)
        }
    }

    func testColouredAndGreyRowsMeetAtTheCardEdges() throws {
        let view = try makeView("""
        Screen { VStack { Card { Row(id: "a") { RowIcon(name: "icon.orange"); RowTitle(text: "A") }; Row(id: "b") { RowIcon(name: "icon.grey"); RowTitle(text: "B") } } }.background("#000000") }
        """)
        let a = try XCTUnwrap(view.pageRect(id: "a")), b = try XCTUnwrap(view.pageRect(id: "b"))
        XCTAssertEqual(a, CGRect(x: 20, y: 0, width: 360, height: 40))
        XCTAssertEqual(b, a.offsetBy(dx: 0, dy: a.height))
        _ = snapshot(view, checking: [
            (21, 1, 0x000000), (200, 1, 0xffffff), (19, 39, 0x000000), (20, 39, 0xffffff),
            (379, 40, 0xffffff), (380, 40, 0x000000), (190, 20, 0xff9500), (190, 60, 0x808080)
        ])
    }

    func testReusedRowMatchesFreshGreyCard() throws {
        let source = """
        state icon = "icon.orange"
        Screen { Card { Row(id: "a") { RowIcon(name: icon); RowTitle(text: "A") } } }
        """
        let view = try makeView(source)
        let orange = snapshot(view, checking: [(190, 20, 0xff9500)])
        view.setAndUpdate("icon", .string("icon.grey"))
        let grey = snapshot(view, checking: [(190, 20, 0x808080)])
        XCTAssertNotEqual(grey, orange)
        XCTAssertEqual(grey, snapshot(try makeView(source.replacingOccurrences(of: "icon.orange", with: "icon.grey"))))
    }

    func testColouredSingleInkTextDrawsLikeATextViewLayer() throws {
        let view = try makeView("""
        Screen { VStack { Text("Reset").color(.red); Text("Plain").color(.text); Text("See [the link](https://t.me)").markdown() } }
        """)
        let texts = glyphs(view)
        XCTAssertEqual(texts.count, 3)
        let colored = try XCTUnwrap(texts.first), plain = try XCTUnwrap(texts.dropFirst().first), link = try XCTUnwrap(texts.dropFirst(2).first)
        let live = colored.sublayers?.compactMap { $0 as? LiveTextLayer } ?? []
        XCTAssertEqual(live.count, 1)
        XCTAssertNil(colored.contents)
        XCTAssertEqual(live.first?.contentsFormat, CALayer().contentsFormat)
        XCTAssertNotNil(plain.contents)
        XCTAssertTrue(plain.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(link.contents)
        XCTAssertTrue(link.sublayers?.contains { $0 is LiveTextLayer } != true)
    }

    func testLiveTextReturnsToTheCacheWhenItsColourTurnsGrey() throws {
        let view = try makeView("""
        state red = true
        Screen { Text("Reset").color(red ? "red" : "text") }
        """)
        let text = try XCTUnwrap(glyphs(view).first)
        XCTAssertTrue(text.sublayers?.contains { $0 is LiveTextLayer } == true)
        view.setAndUpdate("red", .bool(false))
        let layer = try XCTUnwrap(glyphs(view).first)
        XCTAssertTrue(layer.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(layer.contents)
    }
    func testSRGBWindowKeepsSharedEightBitRasters() throws {
        let view = try makeView("""
        Screen { Card { Row(id: "a") { RowIcon(name: "icon.orange"); RowTitle(text: "Reset", color: "red") } } }
        """, space: .sRGB)
        let text = try XCTUnwrap(glyphs(view).first)
        XCTAssertTrue(text.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(text.contents)
        let images = paintLayers(view, "a").compactMap { $0.contents.map { $0 as! CGImage } }
        let icon = try XCTUnwrap(images.first { $0.width == 30 && $0.height == 30 })
        let orange = try XCTUnwrap(view.theme.images?("icon.orange"))
        XCTAssertEqual(try XCTUnwrap(icon.dataProvider?.data) as Data, try XCTUnwrap(orange.dataProvider?.data) as Data)
        XCTAssertEqual(icon.bitsPerComponent, 8)
        XCTAssertEqual(icon.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testAttachingToAnSRGBWindowKeepsTheRenderedLayers() throws {
        var theme = LoomTheme.light
        theme.images = nil
        let doc = try LoomCompiler.compile("Screen { Text(\"Grey text\").color(.secondary).id(\"t\") }", prelude: LoomPrelude.telegram)
        let view = LoomPlatformView.openPage(document: try Document(data: doc.encoded()), context: .init(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        let before = try XCTUnwrap(view.attachmentLayers(id: "t").first)
        _ = mountTestView(view, windows: &windows, sRGB: true)
        view.viewDidChangeBackingProperties()
        view.updateNow()
        XCTAssertTrue(view.attachmentLayers(id: "t").first === before)
    }

    func testColouredTextWithInlineEmojiDrawsLiveWithItsEmojiLayer() throws {
        let view = try makeView("""
        Screen { VStack {
            Text(spans: [["text": "x", "emoji": "1"], ["text": " 100"]]).color("#d2720bff")
            Text(spans: [["text": "x", "emoji": "1"], ["text": " 100", "color": "#d2720bff"]])
        } }
        """)
        let texts = glyphs(view)
        XCTAssertEqual(texts.count, 2)
        let colored = try XCTUnwrap(texts.first), plain = try XCTUnwrap(texts.dropFirst().first)
        XCTAssertEqual(colored.sublayers?.filter { $0 is LiveTextLayer }.count, 1)
        XCTAssertNil(colored.contents)
        XCTAssertEqual(colored.sublayers?.filter { !($0 is LiveTextLayer) }.count, 1)
        XCTAssertTrue(plain.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(plain.contents)
        let live = try XCTUnwrap(colored.sublayers?.first { $0 is LiveTextLayer })
        let w = Int(live.bounds.width * 2), h = Int(live.bounds.height * 2)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        live.draw(in: ctx)
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var ink = 0
        for i in 0..<(ctx.bytesPerRow * h / 4) where data[i * 4 + 3] > 128 { ink += 1 }
        XCTAssertGreaterThan(ink, 20)
    }

    func testColouredTextWithInlineEmojiDrawsLiveInAnSRGBWindowToo() throws {
        let view = try makeView("""
        Screen { VStack {
            Text(spans: [["text": "x", "emoji": "1"], ["text": " 100"]]).color("#d2720bff")
            Text(" 100").color("#d2720bff")
        } }
        """, space: .sRGB)
        let texts = glyphs(view)
        let colored = try XCTUnwrap(texts.first), plain = try XCTUnwrap(texts.dropFirst().first)
        XCTAssertEqual(colored.sublayers?.filter { $0 is LiveTextLayer }.count, 1)
        XCTAssertTrue(plain.sublayers?.contains { $0 is LiveTextLayer } != true)
    }
    func testLiveTextStoreCoversOnlyItsTextWithTheSamePixels() throws {
        let view = try makeView("""
        Screen { VStack(spacing: 0) {
            Text("Reset").color(.red).padding(h: 14, v: 12).fillWidth().id("text0")
            Text("Reset").color(.red).textAlign(.center).padding(h: 14, v: 12).fillWidth().id("text1")
            Text("Reset").color(.red).textAlign(.end).padding(h: 13.5, v: 12).fillWidth().id("text2")
            Text("Summarize unread messages and include sources, then keep going for a second line").color(.red).padding(h: 14, v: 12).fillWidth().id("text3")
        } }
        """)
        let page = try XCTUnwrap(view as? LoomMacPageView)
        if page.prepareScale(.init(percent: 100, backing: 2)) { page.renderAtNewScale() }
        let texts = glyphs(view)
        XCTAssertEqual(texts.count, 4)
        let before = snapshot(view)
        let o = TextLayer.outset
        var references: [CALayer] = []
        for (index, t) in texts.enumerated() {
            let live = try XCTUnwrap(t.sublayers?.first { $0 is LiveTextLayer } as? LiveTextLayer)
            XCTAssertEqual(live.contentsScale, 2)
            XCTAssertNotNil(live.contents)
            let box = try XCTUnwrap(live.box)
            let padded = try XCTUnwrap(view.pageRect(id: "text\(index)", skipHidden: false))
            XCTAssertLessThan(live.bounds.height, padded.height - 16)
            XCTAssertLessThanOrEqual(live.bounds.width, box.size.width + 2 * o.width + 2)
            XCTAssertEqual(live.frame, live.frame.integral)
            XCTAssertNil(t.contents)
            let at = TextLayer.origin(box, bounds: t.bounds, inset: live.inset, align: live.align)
            let full = LiveTextLayer()
            full.box = box
            full.color = live.color
            full.contentsScale = live.contentsScale
            full.frame = t.convert(padded, from: view.layer).insetBy(dx: -o.width, dy: -o.height)
            full.offset = CGPoint(x: at.x - full.frame.minX, y: at.y - full.frame.minY)
            t.addSublayer(full)
            references.append(full)
            live.isHidden = true
            full.prepareContents(space: LoomRasterSpace.of(view.window))
        }
        XCTAssertEqual(before, snapshot(view))
        references.forEach { $0.isHidden = true }
        XCTAssertNotEqual(before, snapshot(view))
    }

    private func snapshot(_ view: any LoomPageView, checking points: [(Int, Int, Int)] = []) -> Data {
        CATransaction.flush()
        let size = view.bounds.size
        let ctx = CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        view.layer!.render(in: ctx)
        let pixels = Data(bytes: ctx.data!, count: ctx.bytesPerRow * ctx.height)
        for (x, y, color) in points {
            let i = (ctx.height - 1 - y * 2) * ctx.bytesPerRow + x * 8
            XCTAssertEqual(pixels[i + 3], 255)
            XCTAssertEqual(Int(pixels[i]) | Int(pixels[i + 1]) << 8 | Int(pixels[i + 2]) << 16, color, "at \(x), \(y)")
        }
        return pixels
    }
}
