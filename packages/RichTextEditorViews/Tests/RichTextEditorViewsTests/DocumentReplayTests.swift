import AppKit
import Colors
import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import RichTextEditorViews
import PlatformServices
import RichTextEditorCore

private final class LeadingControls: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { point.x < 20 && frame.contains(point) ? self : nil }
}

@available(macOS 12, *)
final class DocumentReplayTests: AppKitTestCase {
    private let caretColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let selectionColor = NSColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1)
    private let coverColor = NSColor(srgbRed: 0.8, green: 0, blue: 0.8, alpha: 1)

    private func editor(_ blocks: [CanvasModelBlock], dark: Bool, height: CGFloat = 400) throws -> (DocumentCanvasSession, RichTextEditorView) {
        let scroll = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 420, height: height)), canvas = scroll.canvas
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = scroll.view
        canvas.editorAppearance = EditorAppearance {
            ($0.caretColor, $0.spoilerCoverColor) = (PlatformColor(caretColor), PlatformColor(coverColor))
            ($0.selectionFocused, $0.selectionUnfocused) = (PlatformColor(selectionColor), PlatformColor(selectionColor))
            ($0.defaultForeground, $0.isDark) = (dark ? .white : .black, dark)
        }
        canvas.setModelBlocks(blocks, width: 420)
        layout(canvas)
        scroll.view.needsLayout = true
        scroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(canvas.view))
        addTeardownBlock { withExtendedLifetime(scroll) { window.close() } }
        return (canvas, scroll)
    }

    private func scroll(_ canvas: DocumentCanvasSession, to offset: CGFloat) throws {
        let view = try XCTUnwrap(canvas.view.window?.contentView as? LoomView)
        view.scroll(try XCTUnwrap(view.element(withId: "editor-scroll")), toOffset: offset, animated: false)
    }

    private func bothThemes(_ body: (Bool) throws -> Void) rethrows { for dark in [false, true] { try body(dark) } }

    private func assertCaretAgrees(_ canvas: DocumentCanvasSession, line: UInt = #line) {
        let caret = canvas.currentCaretRect(), index = canvas.accessibilityTextMap.flatIndex(forGlobal: canvas.head)
        XCTAssertEqual(canvas.accessibilityRect(for: NSRange(location: index, length: 0)), caret, line: line)
        XCTAssertTrue(canvas.window?.focusTarget === canvas.view, line: line)
    }

    private func assertUndoAndRedo(_ canvas: DocumentCanvasSession, line: UInt = #line, edit: () -> Void, check: (Bool) throws -> Void) throws {
        let before = canvas.currentModelBlocks(), manager = withUndo(canvas, edit), after = canvas.currentModelBlocks()
        layout(canvas)
        XCTAssertNotEqual(before, after, line: line)
        for command in ["", "undo:", "redo:"] {
            if !command.isEmpty { XCTAssertTrue(canvas.performCommand(Selector(command), sender: nil), line: line) }
            layout(canvas)
            XCTAssertEqual(canvas.currentModelBlocks(), command == "undo:" ? before : after, line: line)
            XCTAssertEqual([manager.canUndo, manager.canRedo], [command != "undo:", command == "undo:"], line: line)
            let caret = canvas.currentCaretRect()
            for offset in [max(0, caret.midY - 100), max(0, caret.midY - 40)] {
                try self.scroll(canvas, to: offset)
                assertCaretAgrees(canvas, line: line)
                XCTAssertTrue(snapshot(canvas).shows(caretColor, in: caret), line: line)
            }
            try check(command != "undo:")
        }
    }

    private func drag(_ canvas: DocumentCanvasSession, _ type: NSEvent.EventType, _ point: CGPoint) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                     windowNumber: canvas.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertTrue(canvas.handlePointer(event))
    }

    func testMarkedCJKTextKeepsItsUnderlineAndCaretThroughScrollUndoAndRedo() throws {
        try bothThemes { dark in
            let (canvas, scroll) = try editor((0 ..< 40).map { .core(para("p\($0)", "Line \($0)")) }, dark: dark)
            let manager = UndoManager()
            manager.groupsByEvent = false
            canvas.undoManagerOverride = manager
            canvas.setCaret(global: canvas.boxes[2].textStart)
            manager.beginUndoGrouping()
            canvas.view.setMarkedText("漢字かな", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            layout(canvas)
            let marked = try XCTUnwrap(canvas.markedTextState?.range)
            let segment = try XCTUnwrap(canvas.selectionRects(globalFrom: marked.location, globalTo: NSMaxRange(marked)).first)
            let underline = CGRect(x: segment.minX + 2, y: segment.maxY - 1, width: segment.width - 6, height: 1)
            XCTAssertTrue(snapshot(canvas).shows(dark ? .white : .black, in: underline))
            XCTAssertTrue(snapshot(canvas).shows(caretColor, in: canvas.currentCaretRect()))
            assertCaretAgrees(canvas)
            try self.scroll(canvas, to: 200)
            assertCaretAgrees(canvas)
            XCTAssertTrue(canvas.hasMarkedText())
            canvas.view.insertText("漢字", replacementRange: NSRange(location: NSNotFound, length: 0))
            manager.endUndoGrouping()
            canvas.breakUndoCoalescing()
            manager.beginUndoGrouping()
            canvas.commitText("!")
            manager.endUndoGrouping()
            let texts = { canvas.accessibilityTextMap.text.components(separatedBy: "\n")[2] }
            XCTAssertEqual(texts(), "漢字!Line 2")
            for (command, expected) in [("undo:", "漢字Line 2"), ("undo:", "Line 2"), ("redo:", "漢字Line 2"), ("redo:", "漢字!Line 2")] {
                XCTAssertEqual(canvas.allowsCommand(Selector(command)), true)
                XCTAssertTrue(canvas.performCommand(Selector(command), sender: nil))
                layout(canvas)
                XCTAssertEqual(texts(), expected)
                assertCaretAgrees(canvas)
            }
        }
    }

    func testRightToLeftSelectionCrossesAQuote() throws {
        try bothThemes { dark in
            let quote = Block.blockQuote(BlockQuote(id: BlockID("q"), children: [para("q0", "שלום עולם"), codeBlock("c")]))
            let (canvas, _) = try editor([.core(para("a", "مرحبا بالعالم")), .core(quote), .core(para("b", "Tail"))], dark: dark)
            let regions = canvas.allLeafRegions()
            canvas.selectedGlobalRange = (regions[0].globalStart + 3, regions[4].globalStart + 2)
            layout(canvas)
            let rects = canvas.selectionRects(globalFrom: canvas.selFrom, globalTo: canvas.selTo), picture = snapshot(canvas)
            XCTAssertEqual(rects.count { canvas.boxes[1].frame.intersects($0) }, 1)
            XCTAssertTrue(rects.count >= 3 && rects.allSatisfy { picture.shows(selectionColor, in: $0) })
            XCTAssertFalse(picture.shows(caretColor, in: canvas.currentCaretRect()))
            let bounds = canvas.accessibilityRect(for: canvas.accessibilityTextMap.flatRange(forGlobal: canvas.selFrom, canvas.selTo))
            XCTAssertEqual(bounds, rects.dropFirst().reduce(rects[0]) { $0.union($1) })
            let quoteFrame = canvas.boxes[1].frame
            XCTAssertTrue(picture.shows(.systemBlue, in: CGRect(x: quoteFrame.minX, y: quoteFrame.midY, width: 3, height: 2), tolerance: 0.2))
        }
    }

    func testNestedListReflowMovesMarkersWithTheirText() throws {
        try bothThemes { dark in
            let text = String(repeating: "Wrapping item ", count: 6)
            let (canvas, _) = try editor((0 ..< 4).map { .core(para("l\($0)", text, list: ListMembership(marker: $0 == 3 ? .checklist : .ordered, level: $0 % 3))) },
                                         dark: dark)
            let before = canvas.boxes.map(\.frame)
            canvas.setFrameSize(NSSize(width: 220, height: 800))
            layout(canvas)
            let picture = snapshot(canvas)
            for (index, box) in canvas.boxes.enumerated() {
                let frame = try XCTUnwrap(canvas.decorationFrame(index == 3 ? "hit" : "marker", of: box))
                XCTAssertGreaterThan(box.frame.height, before[index].height)
                XCTAssertTrue(frame.minY >= box.frame.minY - 5 && frame.maxY <= box.frame.minY + 32)
                XCTAssertEqual(frame.minX, box.frame.minX + CGFloat(index % 3) * StyleSheet.listIndentStep - (index == 3 ? 4 : 0), accuracy: 0.5)
                XCTAssertTrue((0 ... 10).contains { picture.shows(NSColor(white: dark ? 1 : 0, alpha: 1 - CGFloat($0) * 0.08), in: frame, tolerance: 0.2) })
            }
            let marker = try XCTUnwrap(canvas.decorationFrame("marker", of: canvas.boxes[2]))
            canvas.setCaret(global: canvas.boxes[1].textStart + canvas.boxes[1].textLength)
            try assertUndoAndRedo(canvas, edit: { canvas.commitText(text) }, check: { edited in
                let moved = try XCTUnwrap(canvas.decorationFrame("marker", of: canvas.boxes[2]))
                XCTAssertEqual(moved.minX, marker.minX)
                if edited { XCTAssertGreaterThan(moved.minY, marker.minY) } else { XCTAssertEqual(moved, marker) }
            })
        }
    }

    func testLongListDrawsWhereverItIsScrolled() throws {
        try bothThemes { dark in
            let (canvas, scroll) = try editor((0 ..< 600).map { .core(para("l\($0)", "Item", list: ListMembership(marker: .ordered, level: 0))) }, dark: dark)
            for index in [599, 300, 0] {
                let box = canvas.boxes[index]
                try self.scroll(canvas, to: min(max(0, box.frame.midY - 200), canvas.bounds.height - 400))
                let picture = snapshot(scroll.view), marker = try XCTUnwrap(canvas.decorationFrame("marker", of: box))
                for rect in [marker, CGRect(x: box.textOrigin.x, y: box.frame.minY, width: 30, height: box.frame.height)] {
                    let shown = scroll.view.convert(rect, from: canvas.view)
                    XCTAssertTrue((0 ... 10).contains { picture.shows(NSColor(white: dark ? 1 : 0, alpha: 1 - CGFloat($0) * 0.05), in: shown, tolerance: 0.2) })
                }
            }
        }
    }

    func testTheCaretStaysInViewWhileTypingSelectingAndResizing() throws {
        let (canvas, editor) = try editor((0 ..< 40).map { .core(para("p\($0)", "Line \($0)")) }, dark: false, height: 200)
        let steps: [() -> Void] = [{ editor.moveCaretToEnd() }, { canvas.commitText("\nmore") }, { editor.setFrameSize(CGSize(width: 160, height: 90)) },
                                   { editor.selectedRange = (canvas.boxes[0].textStart, canvas.boxes[0].textStart) }]
        for step in steps {
            step()
            editor.scrollCaretToVisible()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertTrue(editor.bounds.insetBy(dx: -4, dy: -1).contains(canvas.view.convert(canvas.currentCaretRect(), to: editor.view)))
        }
        XCTAssertEqual(try XCTUnwrap(canvas.scrolledRect).minY, 0, accuracy: 1)
    }

    func testTheTextIsPaintedWhereASurroundingScreenScrollsTo() throws {
        let (canvas, editor) = try editor((0 ..< 60).map { .core(para("p\($0)", "Line \($0)")) }, dark: false, height: 200), height = Double(editor.contentHeight)
        let outer = LoomView(document: RichEditorLoom.requiredDocument("rich.editor.viewport"), frame: editor.frame, media: { _, _ in ViewportControl(editor.view) }, trust: .app)
        editor.isScrollEnabled = false
        editor.view.window?.contentView = outer
        outer.runtime.handle("layoutViewport", [.double(420), .double(200), .double(height), .bool(true), .bool(false), .double(0)])
        outer.updateNow()
        for offset in [0, height / 2, height - 200] {
            try scroll(canvas, to: offset)
            XCTAssertTrue(snapshot(canvas).shows(.black, in: try XCTUnwrap(canvas.boxes.first { $0.frame.minY > offset + 20 }).frame), "\(offset)")
        }
    }

    func testTableSelectionExtendsWhileTheEditorScrolls() throws {
        try bothThemes { dark in
            let rows = (0 ..< 30).map { row in Row(id: BlockID("r\(row)"), isHeader: row == 0, cells: [cell("a\(row)", "A\(row)"), cell("b\(row)", "B\(row)")]) }
            let table = TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 110), ColumnSpec(width: 110)], rows: rows)
            let (canvas, scroll) = try editor([.core(para("a", "Above")), .core(.table(table))], dark: dark, height: 300)
            let box = try XCTUnwrap(canvas.boxes[1] as? TableBlockBox)
            canvas.setCaret(global: try XCTUnwrap(box.cellTextStart(row: 1, column: 0)))
            canvas.selectTable(.rows(1 ... 1))
            let row = try XCTUnwrap(box.cellRect(row: 1, column: 0)), lower = CGPoint(x: box.contentMinX + box.totalGridWidth / 2, y: row.maxY + 1)
            XCTAssertEqual(canvas.tableResizeKnob(at: CGPoint(x: lower.x, y: lower.y + 20)), .upper)
            try drag(canvas, .leftMouseDown, CGPoint(x: lower.x, y: lower.y + 20))
            for offset in [CGFloat(200), 400] {
                try self.scroll(canvas, to: offset)
                try drag(canvas, .leftMouseDragged, CGPoint(x: lower.x, y: offset + 250))
            }
            try drag(canvas, .leftMouseUp, lower)
            let last = box.rowIndex(atY: 650)
            XCTAssertGreaterThan(last, 10)
            XCTAssertEqual(canvas.tableSelection?.kind, .rows(1 ... last))
            let end = try XCTUnwrap(box.cellRect(row: last, column: 1)), picture = snapshot(canvas)
            XCTAssertTrue(picture.shows(.systemBlue, in: CGRect(x: box.contentMinX + 10, y: end.maxY - 1, width: 30, height: 2), tolerance: 0.2))
            XCTAssertEqual(canvas.tableHandle(at: CGPoint(x: 9, y: end.midY)), .rows(1 ... last))
            XCTAssertTrue(picture.shows(.systemBlue, in: CGRect(x: 14, y: end.midY, width: 3, height: 3), tolerance: 0.2))
            XCTAssertNil(canvas.tableHandle(at: CGPoint(x: 9, y: end.maxY + 4)))
            assertCaretAgrees(canvas)
            canvas.setCaret(global: try XCTUnwrap(box.cellTextStart(row: last, column: 1)))
            try assertUndoAndRedo(canvas, edit: { canvas.insertTableRowBelow() }, check: { edited in
                XCTAssertEqual((canvas.boxes[1] as? TableBlockBox)?.rowCount, edited ? 31 : 30)
                XCTAssertEqual(canvas.activeTable()?.row, edited ? last + 1 : last)
            })
        }
    }

    func testConcealedSpoilersStayCoveredUntilTheCaretTouchesThem() throws {
        try bothThemes { dark in
            var hidden = CharacterAttributes()
            hidden.spoiler = true
            let block = Block.paragraph(ParagraphBlock(id: BlockID("s"), runs: [TextRun(text: "open "), TextRun(text: "hidden", attributes: hidden), TextRun(text: " tail")]))
            let (canvas, _) = try editor([.core(block)], dark: dark)
            let start = canvas.boxes[0].textStart, secret = try XCTUnwrap(canvas.selectionRects(globalFrom: start + 5, globalTo: start + 11).first)
            let cover = coverColor.withAlphaComponent(0.9)
            for (position, covered) in [(0, true), (5, false), (11, false), (12, true)] {
                canvas.setCaret(global: start + position)
                layout(canvas)
                XCTAssertEqual(canvas.spoilerDustViews.count, covered ? 1 : 0)
                if covered { XCTAssertTrue(snapshot(canvas).shows(cover, in: secret.insetBy(dx: 4, dy: 4), tolerance: 0.2)) }
                assertCaretAgrees(canvas)
            }
            canvas.setCaret(global: start)
            try assertUndoAndRedo(canvas, edit: { canvas.commitText("Now ") }, check: { edited in
                let from = canvas.boxes[0].textStart + (edited ? 9 : 5)
                let moved = try XCTUnwrap(canvas.selectionRects(globalFrom: from, globalTo: from + 6).first)
                XCTAssertEqual(canvas.spoilerDustViews.count, 1)
                XCTAssertTrue(snapshot(canvas).shows(cover, in: moved.insetBy(dx: 4, dy: 4), tolerance: 0.2))
            })
        }
    }

    func testResizedMediaGroupKeepsItsViewsBelowTheHighlightAndControls() throws {
        try bothThemes { dark in
            let canvas = try editor([.core(para("a", "Above"))], dark: dark).0
            canvas.mediaGroupMosaic = { ids, width in ids.indices.map { CGRect(x: CGFloat($0) * width / 2, y: 0, width: width / 2, height: 80) } }
            canvas.mediaGroupTileProvider = hostedTiles { _, _, size in NSView(frame: CGRect(origin: .zero, size: size)) }
            canvas.mediaControlsProvider = hostedControls { _ in LeadingControls() }
            canvas.setModelBlocks([.core(para("a", "Above")), .mediaGroup(MediaGroupBlock(id: BlockID("g"), kind: .collage, mediaIDs: ["a", "b"]))], width: 420)
            layout(canvas)
            canvas.selectCollageTile(group: BlockID("g"), index: 1)
            for width in [CGFloat(420), 300] {
                canvas.setFrameSize(NSSize(width: width, height: 400))
                layout(canvas)
                let surface = try XCTUnwrap(canvas.mediaSelectionSurface), tile = try XCTUnwrap(canvas.mediaGroupTileViews["g#1"]?.view)
                let controls = try XCTUnwrap(canvas.mediaControlsViews["g"]?.view)
                XCTAssertEqual(surface.selectionFrame("collage:g#1"), tile.frame)
                let picture = snapshot(canvas)
                XCTAssertTrue(picture.shows(selectionColor, in: tile.frame.insetBy(dx: 10, dy: 10)))
                XCTAssertFalse(picture.shows(selectionColor, in: tile.frame.offsetBy(dx: -tile.frame.width, dy: 0).insetBy(dx: 10, dy: 10)))
                let layers = canvas.view.subviews, middle = CGPoint(x: tile.frame.midX, y: tile.frame.midY)
                XCTAssertTrue(layers.last === controls && layers.firstIndex(of: surface.view) == layers.count - 2)
                XCTAssertTrue(canvas.view.hitTest(middle) === surface.view)
                XCTAssertTrue(canvas.view.hitTest(CGPoint(x: 5, y: middle.y)) === controls)
            }
            canvas.selectCollageTile(group: BlockID("g"), index: 1)
            canvas.setCaret(global: canvas.boxes[0].textStart)
            layout(canvas)
            XCTAssertFalse(snapshot(canvas).shows(selectionColor, in: canvas.bounds))
            assertCaretAgrees(canvas)
            try assertUndoAndRedo(canvas, edit: { canvas.removeCollageTile(group: BlockID("g"), index: 1) }, check: { edited in
                XCTAssertEqual((canvas.boxes[1] as? MediaGroupBlockBox)?.mediaIDs, edited ? ["a"] : ["a", "b"])
                XCTAssertEqual(canvas.mediaGroupTileViews.count, edited ? 1 : 2)
            })
        }
    }
}
