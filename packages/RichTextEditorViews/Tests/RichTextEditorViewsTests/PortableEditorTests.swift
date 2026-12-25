#if !os(macOS)
import Foundation
import LoomCore; import LoomUI
import RichTextEditorCore
import XCTest
@testable import RichTextEditorViews

final class PortableEditorTests: AppKitTestCase {
    private final class Counter { var value = 0 }

    func testWordsFollowTheUnicodeBoundaries() {
        for (text, words) in [
            ("", []), (" \n\t", []), ("don't stop", ["don't", "stop"]), ("can\u{2019}t", ["can\u{2019}t"]), ("3.14, 1,000", ["3.14", "1,000"]), ("x_y a.b", ["x_y", "a.b"]),
            ("e\u{301}t\u{E9}", ["e\u{301}t\u{E9}"]), ("\u{5E9}\u{5DC}\u{5D5}\u{5DD} ok", ["\u{5E9}\u{5DC}\u{5D5}\u{5DD}", "ok"]), ("a\u{1F468}\u{200D}\u{1F469}b", ["a", "b"]), ("\u{1F44D}\u{1F3FD}", []),
            ("\u{30AB}\u{30BF}\u{30AB}\u{30CA}", ["\u{30AB}\u{30BF}\u{30AB}\u{30CA}"]), ("(one)--two", ["one", "two"]),
        ] {
            let source = text as NSString
            XCTAssertEqual(wordRanges(in: source).map(source.substring(with:)), words, text)
        }
    }

    func testUndoRunsAGroupBackwardsAndRedoRunsItAgain() {
        let counter = Counter(), undo = UndoManager()
        func add(_ amount: Int) {
            counter.value += amount
            undo.registerUndo(withTarget: counter) { _ in add(-amount) }
        }
        add(1)
        undo.beginUndoGrouping()
        add(10)
        add(100)
        undo.endUndoGrouping()
        XCTAssertEqual(counter.value, 111)
        undo.undo()
        XCTAssertEqual(counter.value, 1)
        undo.redo()
        XCTAssertEqual(counter.value, 111)
        undo.undo()
        undo.undo()
        XCTAssertEqual([counter.value, undo.canUndo ? 1 : 0, undo.canRedo ? 1 : 0], [0, 0, 1])
        add(5)
        XCTAssertFalse(undo.canRedo)
        undo.undo()
        undo.undo()
        XCTAssertEqual(counter.value, 0)
    }

    func testUndoRunsTheLastActionOfAGroupFirst() {
        let undo = UndoManager(), counter = Counter()
        undo.beginUndoGrouping()
        for digit in 1 ... 3 { undo.registerUndo(withTarget: counter) { $0.value = $0.value * 10 + digit } }
        undo.endUndoGrouping()
        undo.undo()
        XCTAssertEqual(counter.value, 321)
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
        canvas.replaceMedia(blockID: box.id.rawValue, newMediaID: "new")
        XCTAssertEqual(media(), ["new"])
        XCTAssertTrue(canvas.boxes.contains { $0.id == box.id })
        canvas.effectiveUndoManager?.undo()
        XCTAssertEqual(media(), ["old"])
    }

    func testUndoKeepsTheLastLevelsAndForgetsLostTargets() {
        let undo = UndoManager(), counter = Counter()
        undo.levelsOfUndo = 3
        for step in 0 ..< 10 { undo.registerUndo(withTarget: counter) { $0.value = step } }
        for _ in 0 ..< 10 { undo.undo() }
        XCTAssertEqual(counter.value, 7)
        XCTAssertFalse(undo.canUndo)
        undo.registerUndo(withTarget: Counter()) { _ in XCTFail("The target is gone") }
        undo.undo()
    }

    func testALabelIsCutToItsWidthWithAnEllipsis() {
        let font = LoomFont.systemFont(ofSize: 14), label = LoomCoreTextBackend.Label("A long label here", font: font), width = label.size.width
        XCTAssertFalse(label.fitting(width: width).truncated)
        XCTAssertEqual(label.fitting(width: width).label, label)
        let (short, isCut) = label.fitting(width: width / 2)
        XCTAssertTrue(isCut)
        XCTAssertTrue(short.string.hasSuffix("\u{2026}") && short.string.count > 2)
        XCTAssertLessThanOrEqual(short.size.width, width / 2)
        XCTAssertEqual(label.fitting(width: 1).label.string, "\u{2026}")
        XCTAssertEqual(LoomCoreTextBackend.Label("", font: font).fitting(width: 0).truncated, false)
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
                text.replaceUnits(in: NSRange(location: first.utf16.count, length: second.utf16.count), with: NSAttributedString(string: inserted, attributes: [key: 3]))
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
#endif
