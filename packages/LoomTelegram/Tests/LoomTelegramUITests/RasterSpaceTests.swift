import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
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

    private func makeView(_ source: String, space: NSColorSpace? = .displayP3) throws -> LoomView {
        var theme = LoomTheme.light
        let orange = RasterSpaceTests.icon(1, 149 / 255, 0)
        let grey = RasterSpaceTests.icon(0.5, 0.5, 0.5)
        theme.images = { $0 == "icon.orange" ? orange : $0 == "icon.grey" ? grey : nil }
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        if let space { window.colorSpace = space }
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func all(_ view: LoomView, _ match: (Element) -> Bool) -> [Element] {
        view.elements(where: match)
    }

    func testTextIsRasterisedInTheWindowColourSpace() throws {
        let view = try makeView("Screen { Text(\"Grey text\").color(.secondary) }", space: .displayP3)
        let text = try XCTUnwrap(element(view) { $0.kind == .text }?.renderObject as? TextLayer)
        XCTAssertTrue(text.rasterSpace == CGColorSpace(name: CGColorSpace.displayP3)!)
        let image = try XCTUnwrap(text.contents.map { $0 as! CGImage })
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(image.bitsPerComponent, 8)
    }

    func testColourSpaceChangeRerendersText() throws {
        let view = try makeView("Screen { Text(\"Grey text\").color(.secondary) }", space: .sRGB)
        let text = try XCTUnwrap(element(view) { $0.kind == .text })
        XCTAssertEqual((text.renderObject as? TextLayer).flatMap { $0.contents.map { ($0 as! CGImage).colorSpace?.name } } ?? nil, CGColorSpace.sRGB)
        view.window?.colorSpace = .displayP3
        view.viewDidChangeBackingProperties()
        view.updateNow()
        let layer = try XCTUnwrap(text.renderObject as? TextLayer)
        XCTAssertEqual(layer.contents.map { ($0 as! CGImage).colorSpace?.name } ?? nil, CGColorSpace.displayP3)
    }

    func testChromaticRowIconsAreDeepAndOtherIconsAreUntouched() throws {
        let view = try makeView("Screen { Card { Row(id: \"a\") { RowIcon(name: \"icon.orange\"); RowIcon(name: \"icon.grey\"); Image(\"icon.orange\") } }; HStack { Image(\"icon.orange\") } }", space: .displayP3)
        let images = all(view) { $0.kind == .image }.compactMap { view.attachmentLayer(for: $0) }
        XCTAssertEqual(images.count, 4)
        for plain in images.dropFirst(2) {
            let image = plain.contents.map { $0 as! CGImage }
            XCTAssertEqual(image?.bitsPerComponent, 8)
            XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.sRGB)
        }
        let orange = try XCTUnwrap(images.first).contents.map { $0 as! CGImage }
        let grey = try XCTUnwrap(images.dropFirst().first).contents.map { $0 as! CGImage }
        XCTAssertEqual(orange?.bitsPerComponent, 16)
        XCTAssertEqual(orange?.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(grey?.bitsPerComponent, 8)
        XCTAssertEqual(grey?.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testRowWithAColouredIconRendersAsAGroupOverTheCardColour() throws {
        let view = try makeView("""
        Screen { Card { Row(id: "a") { RowIcon(name: "icon.orange"); RowTitle(text: "A") }; Row(id: "b") { RowIcon(name: "icon.grey"); RowTitle(text: "B") } } }
        """)
        let rows = all(view) { $0.style.mask == LoomRasterSpace.group }
        XCTAssertEqual(rows.count, 2)
        let coloured = try XCTUnwrap(rows[0].renderObject as? LoomLayer)
        let grey = try XCTUnwrap(rows[1].renderObject as? LoomLayer)
        XCTAssertTrue(coloured.mask is LoomGroupMask)
        let band = try XCTUnwrap(coloured.sublayers?.first { $0 is LoomGroupBand })
        XCTAssertEqual(band.frame, CGRect(x: 0, y: coloured.bounds.height, width: coloured.bounds.width, height: 1))
        XCTAssertTrue(coloured.sublayers?.first === band)
        XCTAssertEqual(coloured.backgroundColor, view.theme.color(.token("card"), default: "card"))
        XCTAssertNil(grey.mask)
        XCTAssertNil(grey.backgroundColor)
    }

    func testGroupEndsWhenTheIconLosesItsColour() throws {
        let view = try makeView("""
        state icon = "icon.orange"
        Screen { Card { Row(id: "a") { RowIcon(name: icon); RowTitle(text: "A") } } }
        """)
        let row = try XCTUnwrap(all(view) { $0.style.mask == LoomRasterSpace.group }.first)
        XCTAssertTrue((row.renderObject as? LoomLayer)?.mask is LoomGroupMask)
        view.setAndUpdate("icon", .string("icon.grey"))
        let layer = try XCTUnwrap(row.renderObject as? LoomLayer)
        XCTAssertNil(layer.mask)
        XCTAssertNil(layer.backgroundColor)
        XCTAssertNil(layer.groupBackground)
        XCTAssertFalse(layer.sublayers?.contains { $0 is LoomGroupBand } == true)
    }

    func testColouredSingleInkTextDrawsLikeATextViewLayer() throws {
        let view = try makeView("""
        Screen { VStack { Text("Reset").color(.red); Text("Plain").color(.text); Text("See [the link](https://t.me)").markdown() } }
        """)
        let texts = all(view) { $0.kind == .text }.compactMap { view.attachmentLayer(for: $0) as? TextLayer }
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
        let text = try XCTUnwrap(all(view) { $0.kind == .text }.first)
        XCTAssertTrue((text.renderObject as? TextLayer)?.sublayers?.contains { $0 is LiveTextLayer } == true)
        view.setAndUpdate("red", .bool(false))
        let layer = try XCTUnwrap(text.renderObject as? TextLayer)
        XCTAssertTrue(layer.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(layer.contents)
    }
    func testSRGBWindowKeepsSharedEightBitRasters() throws {
        let view = try makeView("""
        Screen { Card { Row(id: "a") { RowIcon(name: "icon.orange"); RowTitle(text: "Reset", color: "red") } } }
        """, space: .sRGB)
        let text = try XCTUnwrap(all(view) { $0.kind == .text }.first?.renderObject as? TextLayer)
        XCTAssertTrue(text.sublayers?.contains { $0 is LiveTextLayer } != true)
        XCTAssertNotNil(text.contents)
        let icon = try XCTUnwrap(all(view) { $0.style.mask == LoomRasterSpace.thumb }.first?.renderObject as? ImageLayer)
        XCTAssertEqual(icon.contents.map { ($0 as! CGImage).bitsPerComponent }, 8)
        let row = try XCTUnwrap(all(view) { $0.style.mask == LoomRasterSpace.group }.first?.renderObject as? LoomLayer)
        XCTAssertNil(row.mask)
        XCTAssertNil(row.groupBackground)
    }

    func testAttachingToAnSRGBWindowKeepsTheRenderedLayers() throws {
        var theme = LoomTheme.light
        theme.images = nil
        let doc = try LoomCompiler.compile("Screen { Text(\"Grey text\").color(.secondary).id(\"t\") }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.updateNow()
        let before = try XCTUnwrap(element(view) { $0.style.id == "t" }?.renderObject as? TextLayer)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        windows.append(window)
        window.contentView = view
        view.viewDidChangeBackingProperties()
        view.updateNow()
        XCTAssertTrue(element(view) { $0.style.id == "t" }?.renderObject === before)
    }

    func testColouredTextWithInlineEmojiDrawsLiveWithItsEmojiLayer() throws {
        let view = try makeView("""
        Screen { VStack {
            Text(spans: [["text": "x", "emoji": "1"], ["text": " 100"]]).color("#d2720bff")
            Text(spans: [["text": "x", "emoji": "1"], ["text": " 100", "color": "#d2720bff"]])
        } }
        """)
        let texts = all(view) { $0.kind == .text }.compactMap { view.attachmentLayer(for: $0) as? TextLayer }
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
        let texts = all(view) { $0.kind == .text }.compactMap { view.attachmentLayer(for: $0) as? TextLayer }
        let colored = try XCTUnwrap(texts.first), plain = try XCTUnwrap(texts.dropFirst().first)
        XCTAssertEqual(colored.sublayers?.filter { $0 is LiveTextLayer }.count, 1)
        XCTAssertTrue(plain.sublayers?.contains { $0 is LiveTextLayer } != true)
    }
    func testLiveTextStoreCoversOnlyItsTextWithTheSamePixels() throws {
        let view = try makeView("""
        Screen { VStack(spacing: 0) {
            Text("Reset").color(.red).padding(h: 14, v: 12).fillWidth()
            Text("Reset").color(.red).textAlign(.center).padding(h: 14, v: 12).fillWidth()
            Text("Reset").color(.red).textAlign(.end).padding(h: 13.5, v: 12).fillWidth()
            Text("Summarize unread messages and include sources, then keep going for a second line").color(.red).padding(h: 14, v: 12).fillWidth()
        } }
        """)
        view.renderer.scale = 2
        view.forceFullRender()
        let texts = all(view) { $0.kind == .text }.compactMap { view.attachmentLayer(for: $0) as? TextLayer }
        XCTAssertEqual(texts.count, 4)
        let before = snapshot(view)
        let o = TextLayer.outset
        var references: [CALayer] = []
        for t in texts {
            let live = try XCTUnwrap(t.sublayers?.first { $0 is LiveTextLayer } as? LiveTextLayer)
            let box = try XCTUnwrap(t.box)
            XCTAssertLessThan(live.bounds.height, t.bounds.height - 16)
            XCTAssertLessThanOrEqual(live.bounds.width, box.size.width + 2 * o.width + 2)
            XCTAssertEqual(live.frame, live.frame.integral)
            XCTAssertNil(t.contents)
            let at = TextLayer.origin(box, bounds: t.bounds, inset: t.inset, align: t.align)
            let full = LiveTextLayer()
            full.box = box
            full.color = live.color
            full.contentsScale = live.contentsScale
            full.frame = t.bounds.insetBy(dx: -o.width, dy: -o.height)
            full.offset = CGPoint(x: at.x + o.width, y: at.y + o.height)
            t.addSublayer(full)
            references.append(full)
            live.isHidden = true
            full.prepareContents(space: t.rasterSpace)
        }
        XCTAssertEqual(before, snapshot(view))
        references.forEach { $0.isHidden = true }
        XCTAssertNotEqual(before, snapshot(view))
    }

    private func snapshot(_ view: LoomView) -> Data {
        CATransaction.flush()
        let size = view.bounds.size
        let ctx = CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        view.layer!.render(in: ctx)
        return Data(bytes: ctx.data!, count: ctx.bytesPerRow * ctx.height)
    }
}
