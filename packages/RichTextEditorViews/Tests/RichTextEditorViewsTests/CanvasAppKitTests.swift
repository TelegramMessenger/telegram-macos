import AppKit
import Colors
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import RichTextEditorCore
import struct RichTextEditorCore.Document
import enum RichTextEditorCore.TextAlignment
@testable import RichTextEditorViews
import XCTest

@available(macOS 12, *)
final class CanvasAppKitTests: AppKitTestCase {
    func test_drawText_isUpright_inFlippedContext() {
        let attr = NSAttributedString(string: "Ag", attributes: [.font: NSFont.systemFont(ofSize: 40)])
        let layout = BlockLayout(attributedString: attr, width: 200)
        let h = max(layout.boundingHeight, 50)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: Int(h),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 200, height: h).fill()
        XCTAssertTrue(layout.textPaint(at: .zero).draw(in: ctx.cgContext, dirtyRect: NSRect(x: 0, y: 0, width: 200, height: h)))
        NSGraphicsContext.restoreGraphicsState()
        func darkPixels(yRange: Range<Int>) -> Int {
            var n = 0
            for y in yRange { for x in 0..<200 { if let c = rep.colorAt(x: x, y: y), c.brightnessComponent < 0.5 { n += 1 } } }
            return n
        }
        let mid = Int(h) / 2
        XCTAssertGreaterThan(darkPixels(yRange: 0..<mid), darkPixels(yRange: mid..<Int(h)),
                             "text rendered upside-down — fragment drawing not upright in flipped space")
    }

    func test_characterIndex_roundTripsKnownCaret() {
        let v = twoParagraphCanvas()
        let w = hostInWindow(v)
        defer { w.orderOut(nil) }
        v.frame = w.contentView!.bounds; v.layoutSubtreeIfNeeded()

        let pos = v.boxes[1].textStart + 2
        let caret = v.caretRect(forGlobal: pos)
        let viewPoint = CGPoint(x: caret.midX, y: caret.midY)
        let screenPoint = w.convertPoint(toScreen: v.view.convert(viewPoint, to: nil))
        XCTAssertEqual(v.view.characterIndex(for: screenPoint), pos, accuracy: 1)
    }

    func test_firstRect_isInScreenCoordinates() {
        let v = twoParagraphCanvas()
        let w = hostInWindow(v)
        defer { w.orderOut(nil) }
        v.frame = w.contentView!.bounds; v.layoutSubtreeIfNeeded()

        let pos = v.boxes[0].textStart + 2
        let screenRect = v.view.firstRect(forCharacterRange: NSRange(location: pos, length: 0), actualRange: nil)
        let viewRect = v.caretRect(forGlobal: pos)
        XCTAssertNotEqual(screenRect.origin, viewRect.origin)
        XCTAssertEqual(screenRect.size.height, viewRect.size.height, accuracy: 0.5)
    }

    func test_onlyTheVisibleBlocksAreDrawn() throws {
        let viewport = CGRect(x: 0, y: 0, width: 320, height: 240)
        let editor = RichTextEditorView(frame: viewport)
        editor.document = Document(blocks: (0 ..< 30).map { para("p\($0)", "Paragraph \($0) quick brown fox jumps over the lazy dog.") })
        editor.view.layoutSubtreeIfNeeded()
        let canvas = editor.canvas
        let rep = try XCTUnwrap(canvas.view.bitmapImageRepForCachingDisplay(in: viewport))
        canvas.view.cacheDisplay(in: viewport, to: rep)
        var nonEmpty = 0
        for y in stride(from: 0, to: min(rep.pixelsHigh, 200), by: 8) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 8) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 { nonEmpty += 1 }
            }
        }
        XCTAssertGreaterThan(nonEmpty, 20)
    }

    func test_canvasIsATextAreaForAccessibility() {
        let canvas = twoParagraphCanvas()
        XCTAssertTrue(canvas.view.isAccessibilityElement())
        XCTAssertEqual(canvas.view.accessibilityRole(), .textArea)
        XCTAssertEqual(canvas.view.accessibilityLabel(), "Text Editor")
        canvas.view.setAccessibilityLabel("Article")
        XCTAssertEqual(canvas.view.accessibilityLabel(), "Article")
    }

    func test_headingsUseTheSerifFace() {
        let sheet = StyleSheet.default
        let heading = sheet.font(for: .heading1, attributes: .plain) as NSFont, bold = sheet.font(for: .heading1, attributes: CharacterAttributes(bold: true)) as NSFont
        XCTAssertTrue(heading.fontName.contains("NewYork") && bold.fontName.contains("NewYork"))
    }

    func test_customFontFamilySurvivesStyleAndTextEdits() {
        var custom = CharacterAttributes()
        (custom.fontFamily, custom.fontSize) = ("Courier", 18)
        let mapper = AttributedStringMapper()
        let paragraph = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hello "), TextRun(text: "world", attributes: custom)])
        let box = BlockBox(paragraph: paragraph, mapper: mapper, width: 320)
        XCTAssertEqual(box.currentParagraph().runs.last?.attributes.fontFamily, "Courier")
        box.style = .heading2
        box.layout.replace(start: 0, end: 5, with: NSAttributedString(string: "Hi", attributes: mapper.attributes(for: CharacterAttributes(), style: .body)))
        XCTAssertEqual(box.currentParagraph().runs.last?.attributes.fontFamily, "Courier")
    }

    func test_emojiFarOutsideTheBoundsAreHiddenOnce() {
        let canvas = DocumentCanvasSession(), layer = CountingLayer()
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "123", instanceID: "first", altText: "👋")
        canvas.emojiLayerProvider = { _, _ in EditorEmojiLayer(layer) }
        canvas.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "\u{FFFC}", attributes: attributes)])], width: 320)
        canvas.frame = CGRect(x: 0, y: 0, width: 320, height: 120)
        canvas.layoutSubtreeIfNeeded()
        layer.visibilityWrites = 0
        canvas.view.bounds.origin.y = 500
        canvas.cullEmojiLayers()
        canvas.cullEmojiLayers()
        XCTAssertTrue(layer.isHidden)
        canvas.view.bounds.origin.y = 0
        canvas.cullEmojiLayers()
        XCTAssertFalse(layer.isHidden)
        XCTAssertEqual(layer.visibilityWrites, 2)
    }

    func testCanvasHasNoParentOutsideAWindow() {
        let editor = RichTextEditorView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        XCTAssertNil(editor.canvas.view.accessibilityParent())
    }

    func test_canvasDoesNotInheritATableAccessibilityParent() {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))

        XCTAssertNil(editor.canvas.view.accessibilityParent(),
                     "the focused canvas must not ask AppKit to synthesize a table-cell accessibility parent")
    }

    func test_overlaysNeverTakeAClickForWhatLiesInThem() {
        let canvas = makeCanvas([para("p", "Text")], width: 200, height: 200)
        for overlay in [canvas.emojiOverlay, canvas.spoilerOverlay] {
            overlay.addSubview(NSView(frame: NSRect(x: 10, y: 10, width: 50, height: 50)))
            XCTAssertNil(overlay.hitTest(NSPoint(x: 20, y: 20)))
        }
    }
}
