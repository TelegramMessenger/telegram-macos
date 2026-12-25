import XCTest
#if os(macOS)
import AppKit
#else
import Foundation
import LoomCore
import PlatformServices
#endif
import RichTextEditorCore
@testable import RichTextEditorViews

@available(macOS 12, *)
final class BlockLayoutTests: AppKitTestCase {
    private func layout(_ s: String) -> BlockLayout {
        #if os(macOS)
        return BlockLayout(attributedString: NSAttributedString(string: s,
            attributes: [.font: NSFont.systemFont(ofSize: 16)]), width: 300)
        #else
        return BlockLayout(attributedString: NSAttributedString(string: s,
            attributes: [.font: LoomFont.systemFont(ofSize: 16).stored]), width: 300)
        #endif
    }

    func test_lengthAndHeight() {
        let l = layout("Hello")
        XCTAssertEqual(l.length, 5)
        XCTAssertGreaterThan(l.boundingHeight, 0)
    }

    func test_caretAdvancesWithOffset() {
        let l = layout("Hello")
        XCTAssertLessThan(l.caretRect(atOffset: 0).minX, l.caretRect(atOffset: 5).minX)
    }

    func test_selectionRectsNonEmptyForRange() {
        let l = layout("Hello")
        XCTAssertFalse(l.selectionRects(start: 0, end: 5).isEmpty)
    }

    func test_closestOffset_nearStartIsZero() {
        let l = layout("Hello")
        XCTAssertEqual(l.closestOffset(toPoint: CGPoint(x: -50, y: 5)), 0)
    }

    func test_closestOffset_tapRightOfShortLastLine_landsAtLineEnd() {
        let l = layout("For decades they were just math. Now we photograph them.")
        let endCaret = l.caretRect(atOffset: l.length)
        XCTAssertGreaterThan(endCaret.midY, l.caretRect(atOffset: 0).midY)
        let offset = l.closestOffset(toPoint: CGPoint(x: 5000, y: endCaret.midY))
        XCTAssertEqual(offset, l.length)
    }

    func test_replaceUpdatesText() {
        let l = layout("Hello")
        l.replace(start: 5, end: 5, with: NSAttributedString(string: "!"))
        XCTAssertEqual(l.length, 6)
    }

    func test_firstLineBaselineFromTop_nilForEmptyText() {
        XCTAssertNil(layout("").firstLineBaselineFromTop)
    }

    private func baselineLayout(multiple: CGFloat) -> BlockLayout {
        #if os(macOS)
        let ps = NSMutableParagraphStyle(); ps.lineHeightMultiple = multiple
        return BlockLayout(attributedString: NSAttributedString(string: "Hi",
            attributes: [.font: NSFont.systemFont(ofSize: 16), .paragraphStyle: ps]), width: 300)
        #else
        var ps = PlatformParagraph(); ps.lineHeightMultiple = multiple
        return BlockLayout(attributedString: NSAttributedString(string: "Hi",
            attributes: [.font: LoomFont.systemFont(ofSize: 16).stored, .paragraphStyle: ps.attribute]), width: 300)
        #endif
    }

    #if os(macOS)
    func test_firstLineBaselineFromTop_growsWithLineHeightMultiple() {
        let plain = baselineLayout(multiple: 1.0).firstLineBaselineFromTop ?? 0
        let tall  = baselineLayout(multiple: 1.5).firstLineBaselineFromTop ?? 0
        XCTAssertGreaterThan(tall, plain)
    }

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
    #endif

    private func referenceClosestOffset(in layout: BlockLayout, toPoint point: CGPoint) -> Int {
        var best = 0
        var bestDy = CGFloat.greatestFiniteMagnitude
        var bestDx = CGFloat.greatestFiniteMagnitude
        for offset in 0...layout.length {
            let caret = layout.caretRect(atOffset: offset)
            let dy = point.y < caret.minY ? caret.minY - point.y
                   : point.y > caret.maxY ? point.y - caret.maxY : 0
            let dx = abs(caret.midX - point.x)
            if dy < bestDy - 0.5 || (dy <= bestDy + 0.5 && dx < bestDx) {
                bestDy = dy; bestDx = dx; best = offset
            }
        }
        return best
    }

    private func referenceVisualLineBoundary(in layout: BlockLayout, atOffset offset: Int, forward: Bool) -> Int {
        let clamped = max(0, min(offset, layout.length))
        let band = layout.caretRect(atOffset: clamped)
        func onSameLine(_ o: Int) -> Bool {
            let r = layout.caretRect(atOffset: o)
            return r.minY < band.maxY - 0.5 && r.maxY > band.minY + 0.5
        }
        if forward {
            var end = clamped
            while end < layout.length, onSameLine(end + 1) { end += 1 }
            return end
        }
        var start = clamped
        while start > 0, onSameLine(start - 1) { start -= 1 }
        return start
    }

    func test_closestOffsetAndVisualLineBoundary_matchReferenceAcrossWrappedUnicodeAndRTL() {
        let samples = [
            "For decades they were just math. Now we photograph them across wrapped lines with spaces and punctuation.",
            "office 👩🏽‍🚀 مرحبا e\u{301} 🇦🇪 hello world wrapped line with mixed scripts שלום عربي 123456 end.",
            "short"
        ]
        for sample in samples {
            let l = layout(sample)
            let h = max(l.boundingHeight, 24)
            let points: [CGPoint] = [
                CGPoint(x: -20, y: -10),
                CGPoint(x: 0, y: 5),
                CGPoint(x: 150, y: h * 0.25),
                CGPoint(x: 290, y: h * 0.5),
                CGPoint(x: 60, y: h * 0.75),
                CGPoint(x: 500, y: h - 2),
                CGPoint(x: 100, y: h + 40)
            ]
            for pt in points {
                XCTAssertEqual(l.closestOffset(toPoint: pt), referenceClosestOffset(in: l, toPoint: pt), "\(sample) @ \(pt)")
            }
            let step = max(1, l.length / 12)
            for offset in stride(from: 0, through: l.length, by: step) {
                XCTAssertEqual(l.visualLineBoundary(atOffset: offset, forward: false), referenceVisualLineBoundary(in: l, atOffset: offset, forward: false), "\(sample) start @ \(offset)")
                XCTAssertEqual(l.visualLineBoundary(atOffset: offset, forward: true), referenceVisualLineBoundary(in: l, atOffset: offset, forward: true), "\(sample) end @ \(offset)")
            }
        }
    }

    func test_cachedHeightAndAttributeFlagsInvalidateOnWidthAndStorageEdits() throws {
        let l = layout("Short words that wrap when narrow.")
        let wideHeight = l.boundingHeight
        l.setWidth(300)
        XCTAssertEqual(l.boundingHeight, wideHeight)

        l.setWidth(80)
        let narrowHeight = l.boundingHeight
        XCTAssertGreaterThan(narrowHeight, wideHeight)

        XCTAssertFalse(l.hasSpoilers)
        XCTAssertFalse(l.hasAttachments)
        let storage = l.flow.text
        storage.addAttribute(.rtSpoiler, value: true, range: NSRange(location: 0, length: 5))
        XCTAssertTrue(l.hasSpoilers)
        storage.removeAttribute(.rtSpoiler, range: NSRange(location: 0, length: 5))
        XCTAssertFalse(l.hasSpoilers)

        #if os(macOS)
        let attachment = NSTextAttachment()
        l.replace(start: l.length, end: l.length, with: NSAttributedString(attachment: attachment))
        XCTAssertTrue(l.hasAttachments)

        let tallerHeight = l.boundingHeight
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 40), range: NSRange(location: 0, length: 5))
        XCTAssertGreaterThan(l.boundingHeight, tallerHeight)
        #else
        let attachment = EmojiTextAttachment(ref: EmojiRef(id: "1", instanceID: "1"), scale: 1.0)
        l.replace(start: l.length, end: l.length, with: NSAttributedString(string: "\u{FFFC}", attributes: [.attachment: attachment.attribute]))
        XCTAssertTrue(l.hasAttachments)
        storage.addAttribute(.font, value: LoomFont.systemFont(ofSize: 40).stored, range: NSRange(location: 0, length: 5))
        XCTAssertEqual(LoomFont.stored(storage.attribute(.font, at: 0, effectiveRange: nil))?.pointSize, 40)
        #endif
    }

    func test_blockBoxCachedRunsInvalidateOnStorageAndStyleEditsAndPreserveFontFamilies() throws {
        let mapper = AttributedStringMapper()
        var customAttrs = CharacterAttributes()
        #if os(macOS)
        customAttrs.fontFamily = "Courier"
        #else
        customAttrs.italic = true
        #endif
        customAttrs.fontSize = 18
        var boldAttrs = CharacterAttributes()
        boldAttrs.bold = true
        let initial = ParagraphBlock(id: BlockID("p"), runs: [
            TextRun(text: "Hello ", attributes: boldAttrs),
            TextRun(text: "world", attributes: customAttrs)
        ])
        let box = BlockBox(paragraph: initial, mapper: mapper, width: 320)
        let snap1 = box.currentParagraph()
        let snap2 = box.currentParagraph()
        XCTAssertEqual(snap1, snap2)
        XCTAssertEqual(snap1.runs.count, 2)
        XCTAssertNil(snap1.runs[0].attributes.fontFamily)
        XCTAssertTrue(snap1.runs[0].attributes.bold)
        #if os(macOS)
        XCTAssertEqual(snap1.runs[1].attributes.fontFamily, "Courier")
        #else
        XCTAssertTrue(snap1.runs[1].attributes.italic)
        XCTAssertEqual(snap1.runs[1].attributes.fontSize, 18)
        #endif

        box.style = .heading2
        let styled = box.currentParagraph()
        XCTAssertEqual(styled.style, .heading2)
        XCTAssertEqual(styled.runs, snap1.runs)

        box.layout.replace(start: 0, end: 5, with: NSAttributedString(string: "Hi", attributes: mapper.attributes(for: CharacterAttributes(), style: .body)))
        let afterEdit = box.currentParagraph()
        XCTAssertEqual(afterEdit.runs.map(\.text).joined(), "Hi world")
        #if os(macOS)
        XCTAssertEqual(afterEdit.runs.last?.attributes.fontFamily, "Courier")
        #else
        XCTAssertEqual(afterEdit.runs.last?.attributes.italic, true)
        XCTAssertEqual(afterEdit.runs.last?.attributes.fontSize, 18)
        #endif
    }
}
