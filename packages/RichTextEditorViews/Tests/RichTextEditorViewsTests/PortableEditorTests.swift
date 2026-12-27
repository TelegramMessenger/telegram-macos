import Foundation
import LoomCore; import LoomNavigation; import LoomSignalBridge; import LoomUI
import RichTextEditorCore
import XCTest
import PlatformServices
@testable import RichTextEditorViews

final class PortableEditorTests: AppKitTestCase {
    func testHomeAndEndThroughTheWindow() throws {
        let (canvas, window) = host(blocks: [para("p", "ABCD")])
        func key(_ name: String, _ modifiers: LoomModifierFlags = []) throws {
            let code = try XCTUnwrap(LoomKeyNames.code(of: name))
            XCTAssertTrue(window.send(RawTestEvent(.keyDown, in: window, key: code, modifiers: modifiers)))
        }
        canvas.moveCaretToEnd()
        try key("home")
        canvas.commitText("X")
        try key("left")
        try key("end")
        canvas.commitText("Y")
        XCTAssertEqual(canvas.string, "XABCDY")
        XCTAssertEqual(canvas.head, canvas.lastRenderableGlobal())

        canvas.setBlocks([para("p", "ABCD")], width: 400)
        canvas.moveCaretToEnd()
        try key("home", .shift)
        XCTAssertEqual(canvas.selectedText(), "ABCD")
        canvas.commitText("X")
        try key("home", .command)
        try key("end", .shift)
        XCTAssertEqual(canvas.selectedText(), "X")
        canvas.commitText("Y")
        XCTAssertEqual(canvas.string, "Y")
    }

    func testPlainWindowEventsPlaceTheCaretAndSelectText() throws {
        let (canvas, window) = host(blocks: [para("p", "Hello world")])
        let start = canvas.boxes[0].textStart
        func point(_ offset: Int) -> CGPoint {
            let caret = canvas.caretRect(forGlobal: start + offset)
            return canvas.view.convert(CGPoint(x: caret.midX, y: caret.midY), to: nil)
        }
        window.makeFirstResponder(nil)
        XCTAssertTrue(window.send(RawTestEvent(.primaryDown, in: window, at: point(2))))
        XCTAssertTrue(window.firstResponder === canvas.view)
        XCTAssertEqual([canvas.anchor, canvas.head], [start + 2, start + 2])
        _ = window.send(RawTestEvent(.primaryDragged, in: window, at: point(7)))
        _ = window.send(RawTestEvent(.primaryUp, in: window, at: point(7)))
        XCTAssertEqual(canvas.text(inGlobalRange: canvas.selFrom, canvas.selTo), "llo w")
    }

    func testPlainKeysMoveDeleteAndSplitAListItem() {
        let (canvas, window) = host(blocks: [para("p", "ab", list: ListMembership(marker: .bullet))])
        canvas.setCaret(global: canvas.boxes[0].textStart + 1)
        _ = window.send(RawTestEvent(.keyDown, in: window, key: 124))
        XCTAssertEqual(canvas.head, canvas.boxes[0].textStart + 2)
        _ = window.send(RawTestEvent(.keyDown, in: window, key: 51, characters: "\u{7f}"))
        _ = window.send(RawTestEvent(.keyDown, in: window, key: 36, characters: "\r"))
        XCTAssertEqual(canvas.currentParagraphs().map { $0.runs.map(\.text).joined() }, ["a", ""])
        XCTAssertEqual(canvas.currentParagraphs().map(\.list?.marker), [.bullet, .bullet])
    }

    func testAWideTableScrollsSidewaysWithTheWheel() throws {
        let columns = (0 ..< 6).map { _ in ColumnSpec(width: 200) }
        let row = Row(id: BlockID("r"), cells: (0 ..< 6).map { cell("c\($0)", "Cell") })
        let (canvas, window) = host(blocks: [.table(TableBlock(id: BlockID("t"), columns: columns, rows: [row]))])
        let table = try XCTUnwrap(canvas.boxes[0] as? TableBlockBox)
        XCTAssertGreaterThan(table.maxScrollX, 0)
        let point = canvas.view.convert(CGPoint(x: table.frame.midX, y: table.frame.midY), to: nil)
        _ = window.send(RawTestEvent(.scroll, in: window, at: point, scroll: CGSize(width: -30, height: 2)))
        XCTAssertEqual(table.scrollX, 30, accuracy: 0.5)
        _ = window.send(RawTestEvent(.scroll, in: window, at: point, scroll: CGSize(width: 0, height: -30)))
        XCTAssertEqual(table.scrollX, 30, accuracy: 0.5)
    }

    func testAShorterDocumentPullsTheSelectionBack() {
        let canvas = makeCanvas([para("p", "A long line of text")])
        canvas.selectedGlobalRange = (canvas.boxes[0].textStart + 2, canvas.boxes[0].textStart + 15)
        canvas.setBlocks([para("q", "ab")], width: 320)
        XCTAssertLessThan(canvas.documentSizeValue, 15)
        XCTAssertLessThanOrEqual(max(canvas.anchor, canvas.head), canvas.documentSizeValue)
    }

    func testOnlyAMovedCaretIsReported() {
        let canvas = makeCanvas([para("p", "Text")]), start = canvas.boxes[0].textStart
        canvas.setCaret(global: start)
        var moves = 0
        canvas.onCaretMoved = { moves += 1 }
        canvas.setCaret(global: start + 2)
        XCTAssertEqual(moves, 1)
        canvas.selectedGlobalRange = (start, start + 4)
        moves = 0
        canvas.toggleBold()
        XCTAssertEqual(moves, 0)
    }

    func testReplacedMediaKeepsItsBlockAndUndoBringsTheOldOneBack() throws {
        let canvas = makeCanvas([para("p", "Text")])
        canvas.insertMediaBlock(kind: .image, mediaID: "old")
        let box = try XCTUnwrap(canvas.boxes.first { $0 is MediaBlockBox })
        func media() -> [String] { canvas.currentModelBlocks().compactMap { if case let .media(block) = $0 { return block.mediaID }; return nil } }
        let undo = withUndo(canvas) { canvas.replaceMedia(blockID: box.id.rawValue, newMediaID: "new") }
        XCTAssertEqual(media(), ["new"])
        XCTAssertTrue(canvas.boxes.contains { $0.id == box.id })
        undo.undo()
        XCTAssertEqual(media(), ["old"])
    }

    func testFormatsReachTheRunsAndUndoTakesThemBack() {
        let canvas = makeCanvas([para("p", "Bold words")])
        canvas.selectedGlobalRange = (canvas.boxes[0].textStart, canvas.boxes[0].textStart + 4)
        canvas.toggleBold()
        canvas.toggleItalic()
        canvas.toggleInlineCode()
        let first = runs(canvas, "p")[0]
        XCTAssertEqual(first.text, "Bold")
        XCTAssertTrue(first.attributes.bold && first.attributes.italic && first.attributes.inlineCode)
        XCTAssertFalse(runs(canvas, "p")[1].attributes.bold)
        for _ in 0 ..< 3 { canvas.effectiveUndoManager?.undo() }
        XCTAssertEqual(runs(canvas, "p").map(\.text), ["Bold words"])
    }

    func testEditsNextToJoinedCharactersKeepEveryOtherUnit() {
        let key = NSAttributedString.Key("mark")
        for (first, second) in [("e", "\u{301}"), ("a", "\u{200D}"), ("\u{1F468}", "\u{200D}\u{1F469}"), ("\u{1F44D}", "\u{1F3FD}"), ("\u{1F1E6}", "\u{1F1F2}"), ("\r", "\n"), ("a", "b")] {
            for inserted in ["", "x", "\u{301}"] {
                let text = NSMutableAttributedString(string: first, attributes: [key: 1])
                text.append(NSAttributedString(string: second + "z", attributes: [key: 2]))
                text.replaceExactly(in: NSRange(location: first.utf16.count, length: second.utf16.count), with: NSAttributedString(string: inserted, attributes: [key: 3]))
                XCTAssertTrue(text.string.utf16.elementsEqual((first + inserted + "z").utf16), "\(first.debugDescription) \(second.debugDescription) \(inserted.debugDescription)")
                let marks = (0 ..< text.length).map { text.attribute(key, at: $0, effectiveRange: nil) as? Int }
                XCTAssertEqual(marks, first.utf16.map { _ in 1 } + inserted.utf16.map { _ in 3 } + [2])
            }
        }
    }

    func testTheTextHoldsOnlyFoundationObjects() throws {
        var linked = CharacterAttributes(), hidden = CharacterAttributes(), emoji = CharacterAttributes()
        linked.link = "https://a.bc"
        linked.bold = true
        hidden.spoiler = true
        hidden.inlineCode = true
        hidden.strikethrough = true
        emoji.emoji = EmojiRef(id: "7", instanceID: "1", altText: "a")
        let runs = [TextRun(text: "Plain "), TextRun(text: "link", attributes: linked), TextRun(text: "code", attributes: hidden), TextRun(text: "\u{FFFC}", attributes: emoji)]
        let canvas = makeCanvas([.paragraph(ParagraphBlock(id: BlockID("p"), style: .heading1, runs: runs)), .code(CodeBlock(id: BlockID("c"), language: "swift", runs: [TextRun(text: "let a = 1")]))])
        canvas.setCaret(global: canvas.boxes[0].textStart + 2)
        canvas.commitText("new")
        canvas.insertFormula(latex: "x^2")
        canvas.insertInlineButton(with: ButtonRef(label: [TextRun(text: "Open")], action: .disabled))
        var keys: Set<NSAttributedString.Key> = []
        for region in canvas.allLeafRegions() {
            let text = region.layout.attributedString
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { fields, _, _ in
                for (key, value) in fields {
                    keys.insert(key)
                    XCTAssertTrue((value as AnyObject) is NSObject, "\(key.rawValue) holds \(type(of: value))")
                }
            }
        }
        XCTAssertTrue(keys.isSuperset(of: [.font, .foregroundColor, .paragraphStyle, .attachment, .link]), "\(keys.map(\.rawValue))")
    }

    func testDeletingAnAccentKeepsTheLetterAndUndoBringsItBack() {
        let canvas = makeCanvas([para("p", "caf\u{E9} e\u{301}t")]), start = canvas.boxes[0].textStart
        canvas.selectedGlobalRange = (start + 6, start + 7)
        canvas.commitText("")
        XCTAssertEqual(runs(canvas, "p").map(\.text).joined(), "caf\u{E9} et")
        canvas.effectiveUndoManager?.undo()
        XCTAssertTrue(runs(canvas, "p").map(\.text).joined().utf16.elementsEqual("caf\u{E9} e\u{301}t".utf16))
    }

    func testAButtonTakesTheWidthOfItsLabel() throws {
        let button = ButtonRef(label: [TextRun(text: "Open")], action: .disabled), long = ButtonRef(label: [TextRun(text: "Open the settings")], action: .disabled)
        let canvas = makeCanvas([.buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button, long], alignment: .left))])
        let row = try XCTUnwrap(canvas.boxes[0] as? ButtonRowBox)
        XCTAssertGreaterThan(row.pillFrames[1].width, row.pillFrames[0].width)
        XCTAssertGreaterThan(row.pillFrames[0].width, 14)
    }
}
