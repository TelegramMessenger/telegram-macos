import AppKit
import XCTest
@testable import LoomCompiler
import LoomApp; @testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class RichTextTests: XCTestCase {
    func testMarkdownMatchesLegacyParsing() {
        var md = LoomMarkdown.parse("Tap **here** to [learn more](https://telegram.org) now")
        XCTAssertEqual(md.string, "Tap here to learn more now")
        XCTAssertEqual(md.bold, [NSRange(location: 4, length: 4)])
        XCTAssertEqual(md.links.map { $0.range }, [NSRange(location: 12, length: 10)])
        XCTAssertEqual(md.links.map { $0.target }, ["https://telegram.org"])

        md = LoomMarkdown.parse("**[bold link](x)** and **open")
        XCTAssertEqual(md.string, "bold link and open")
        XCTAssertEqual(md.bold, [NSRange(location: 0, length: 9)])
        XCTAssertEqual(md.links.first?.range, NSRange(location: 0, length: 9))

        md = LoomMarkdown.parse("[a\\]b](c\\)d) [not a link] [x](y")
        XCTAssertEqual(md.string, "a]b [not a link] [x](y")
        XCTAssertEqual(md.links.first?.target, "c)d")
        XCTAssertEqual(md.links.count, 1)

        md = LoomMarkdown.parse("code to t***@g***.com\n\n[Cancel]()", bold: false)
        XCTAssertEqual(md.string, "code to t***@g***.com\n\nCancel")
        XCTAssertTrue(md.bold.isEmpty)
        XCTAssertEqual(md.links.map { $0.target }, [""])
        XCTAssertFalse(LoomMarkdown.needsParsing("a **b**", bold: false))
        md = LoomMarkdown.parse("plain")
        XCTAssertEqual(md.string, "plain")
        XCTAssertTrue(md.bold.isEmpty && md.links.isEmpty)
    }

    let source = """
    Screen {
        Footer(text: "Plain footer")
        Footer(text: "Read **the terms** or [open the link](tg://x) please")
        Text("Same **text**").font(.caption)
    }
    """

    func makeView() throws -> (any LoomPageView, NSWindow) { try makeWindowedView(source) }

    func linkPoint(_ view: any LoomPageView, _ e: Element) throws -> CGPoint {
        let box = try XCTUnwrap(view.textBox(e))
        let link = try XCTUnwrap(box.links.first)
        let line = try XCTUnwrap(box.lines.first)
        let x = (CTLineGetOffsetForStringIndex(line, link.range.location, nil) + CTLineGetOffsetForStringIndex(line, link.range.location + link.range.length, nil)) / 2
        let frame = view.frameInRoot(e)
        return CGPoint(x: frame.minX + e.style.padding.leading + box.origins[0].x + x, y: frame.minY + e.style.padding.top + box.origins[0].y - 4)
    }

    func click(_ view: any LoomPageView, _ p: CGPoint, count: Int = 1) {
        let w = view.convert(p, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with: type, location: w, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
            if type == .leftMouseDown { view.mouseDown(with: e) } else { view.mouseUp(with: e) }
        }
    }

    func testFooterLinkClickEmitsTheTarget() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        let footer = try text(view, prefix: "Read")
        let p = try linkPoint(view, footer)
        XCTAssertEqual(view.link(at: p)?.1, "tg://x")
        click(view, p)
        XCTAssertEqual(events.map { $0.0 }, ["link"])
        XCTAssertEqual(events.first?.1, [.string("tg://x")])
        click(view, p, count: 2)
        XCTAssertEqual(events.count, 1)
        XCTAssertNil(view.link(at: CGPoint(x: p.x - 150, y: p.y)))
        _ = window
    }

    func testPlainTextIsUnchangedAndMarkersAreStripped() throws {
        let (view, window) = try makeView()
        let plain = try text(view, prefix: "Plain")
        let ts = TextSystem(theme: .light)
        let doc = try LoomCompiler.compile("VStack { Text(\"Plain footer\").font(.caption).padding(leading: 34, top: 9, bottom: 3, trailing: 20) }")
        let rt = LoomRustSession(document: doc)
        _ = rt.flush()
        var bare: Element?
        rt.root.forEachDescendant { if $0.kind == .text { bare = $0 } }
        XCTAssertEqual(ts.measureText(bare!, maxWidth: 366), view.textSystem.measureText(plain, maxWidth: 366))
        XCTAssertTrue((view.textBox(plain))?.links.isEmpty ?? false)

        let footer = try text(view, prefix: "Read")
        let rows = try XCTUnwrap(view.spokenTree(at: nil, sensitive: false)).rows
        XCTAssertEqual(rows.first { $0.0.node == footer.node }?.2.label, "Read the terms or open the link please")
        let raw = try text(view, prefix: "Same")
        XCTAssertEqual(rows.first { $0.0.node == raw.node }?.2.label, "Same **text**")
        _ = window
    }

    func testBoldIsWiderAndLinksAreColoured() throws {
        let (view, window) = try makeView()
        let footer = try text(view, prefix: "Read")
        let box = try XCTUnwrap(view.textBox(footer))
        let runs = CTLineGetGlyphRuns(box.lines[0]) as! [CTRun]
        var weights: Set<String> = []
        var colours: Set<CGColor> = []
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            if let font = attrs[kCTFontAttributeName] { weights.insert(CTFontCopyName(font as! CTFont, kCTFontStyleNameKey) as String? ?? "") }
            if let c = attrs[kCTForegroundColorAttributeName] { colours.insert(c as! CGColor) }
            XCTAssertNil(attrs[kCTForegroundColorFromContextAttributeName])
        }
        XCTAssertEqual(weights.count, 2)
        XCTAssertEqual(colours.count, 2)
        let header = try XCTUnwrap(view.textBox(text(view, prefix: "Same")))
        XCTAssertTrue(header.links.isEmpty)
        _ = window
    }

    func testBoldRunsTakeTheirOwnColour() throws {
        let source = """
        VStack {
            Text("**host.example**:443").color(.secondary).markdown(["weight": "medium", "color": "text"])
            Text("**plain**:443").color(.secondary).markdown("medium")
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomPlatformView.openPage(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let (_, window) = makeWindowedView(view)
        func colours(_ prefix: String) throws -> [CGColor?] {
            let box = try XCTUnwrap(view.textBox(text(view, prefix: prefix)))
            return (CTLineGetGlyphRuns(box.lines[0]) as! [CTRun]).map { (CTRunGetAttributes($0) as NSDictionary)[kCTForegroundColorAttributeName].map { $0 as! CGColor } }
        }
        let coloured = try colours("**host")
        XCTAssertEqual(coloured.count, 2)
        XCTAssertEqual(coloured[0], view.theme.color(.token("text"), default: "text"))
        XCTAssertEqual(coloured[1], view.theme.color(.token("secondary"), default: "text"))
        XCTAssertEqual(Set(try colours("**plain").map { $0 == nil }), [true])
        _ = window
    }
}
