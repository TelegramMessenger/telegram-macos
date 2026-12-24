import Foundation
@testable import PlatformServices
import XCTest

final class DesktopTextEditorTests: XCTestCase {
    private static let bold = NSAttributedString.Key("bold"), link = NSAttributedString.Key("link")

    private final class Host: PlatformTextEditingHost {
        var refused = ""
        var limit = Int.max
        var texts = 0, selections = 0, histories = 0

        func allowsEditorChange(in _: NSRange, replacement: String) -> Bool { refused.isEmpty || !replacement.contains(refused) }
        func filterEditorSelection(_ proposed: NSRange, from _: NSRange) -> NSRange { NSRange(location: min(limit, proposed.location), length: min(max(0, limit - proposed.location), proposed.length)) }
        func editorTextChanged() { texts += 1 }
        func editorSelectionChanged() { selections += 1 }
        func editorHistoryApplied() { histories += 1 }
    }

    private func editor(_ text: String = "", bold ranges: [NSRange] = []) -> DesktopTextEditor {
        let editor = DesktopTextEditor(), value = NSMutableAttributedString(string: text)
        for range in ranges { value.addAttribute(Self.bold, value: true, range: range) }
        editor.reset(value, selection: NSRange(location: value.length, length: 0))
        return editor
    }

    private func at(_ location: Int, _ length: Int = 0) -> NSRange { NSRange(location: location, length: length) }

    private func bolds(_ editor: DesktopTextEditor) -> [NSRange] {
        let text = editor.attributedString()
        var found: [NSRange] = []
        text.enumerateAttribute(Self.bold, in: NSRange(location: 0, length: text.length)) { value, range, _ in if value != nil { found.append(range) } }
        return found
    }

    func testTypedTextTakesTheFormattingBeforeTheCaret() {
        let editor = editor("one two", bold: [at(0, 3)])
        editor.take(DesktopTextState(text: "one two", selection: at(3)))
        editor.take(DesktopTextState(text: "ones two", selection: at(4)))
        XCTAssertEqual(bolds(editor), [at(0, 4)])
        editor.take(DesktopTextState(text: "ones two", selection: at(8)))
        editor.take(DesktopTextState(text: "ones twos", selection: at(9)))
        XCTAssertEqual(bolds(editor), [at(0, 4)])
    }

    func testAReplacementAwayFromTheCaretTakesTheFormattingAroundIt() {
        let editor = editor("teh end", bold: [at(0, 3)])
        editor.take(DesktopTextState(text: "the end", selection: at(7)))
        XCTAssertEqual(bolds(editor), [at(0, 3)])
        XCTAssertTrue(editor.typingAttributes.isEmpty)
    }

    func testARepeatedCharacterIsInsertedAtTheCaret() {
        XCTAssertEqual(DesktopTextEditor.edit(from: "aaaa", to: "aaaaa", near: 2)?.range, at(1))
        XCTAssertEqual(DesktopTextEditor.edit(from: "abab", to: "ab", near: 0)?.range, at(0, 2))
        XCTAssertEqual(DesktopTextEditor.edit(from: "abab", to: "ab", near: 2)?.range, at(2, 2))
        XCTAssertNil(DesktopTextEditor.edit(from: "a", to: "a", near: 0))
    }

    func testAnEditFarFromTheCaretKeepsTheTextBetween() {
        let editor = editor("first last end", bold: [at(6, 4)])
        editor.take(DesktopTextState(text: "irst last end", selection: at(13)))
        XCTAssertEqual(bolds(editor), [at(5, 4)])
    }

    func testAnEditNeverSplitsASurrogatePair() throws {
        let edit = try XCTUnwrap(DesktopTextEditor.edit(from: "a😀b", to: "a😁b", near: 3))
        XCTAssertEqual(edit.range, at(1, 2))
        XCTAssertEqual(edit.text, "😁")
        let accents = try XCTUnwrap(DesktopTextEditor.edit(from: "é", to: "e\u{301}", near: 2))
        XCTAssertEqual(accents.text, "e\u{301}")
    }

    func testEditingPartOfAComposedCharacterKeepsTheRestOfTheDraft() {
        for (before, after) in [("cafe\u{301}!", "cafe!"), ("a👍🏼b", "a👍🏿b"), ("1️⃣?", "1?")] {
            let editor = editor(before)
            XCTAssertTrue(editor.take(DesktopTextState(text: after, selection: at(after.utf16.count - 1))))
            XCTAssertEqual(Array(editor.string.utf16), Array(after.utf16))
            editor.undo()
            XCTAssertEqual(Array(editor.string.utf16), Array(before.utf16))
        }
        let editor = editor("a👍🏼b", bold: [at(1, 2)])
        editor.replaceText(in: at(3, 2), with: NSAttributedString(string: "🏿"))
        XCTAssertEqual(editor.string, "a👍🏿b")
        XCTAssertEqual(bolds(editor), [at(1, 2)])
    }

    func testTypingBeforeAJoinedConjunctKeepsTheWord() {
        let typed = "\u{995}\u{9CD}\u{9B7}"
        for word in ["\u{9B0}\u{200D}\u{9CD}\u{9AF}\u{9BE}\u{9AC}", "\u{930}\u{200D}\u{94D}\u{92F}"] {
            let length = word.utf16.count, editor = editor("a " + word, bold: [at(2, length)])
            editor.take(DesktopTextState(text: "a " + word, selection: at(2)))
            for count in 1 ... 3 {
                let text = "a " + String(typed.unicodeScalars.prefix(count)) + word
                XCTAssertTrue(editor.take(DesktopTextState(text: text, selection: at(2 + count))))
                XCTAssertEqual(Array(editor.string.utf16), Array(text.utf16))
                XCTAssertEqual(bolds(editor), [at(2 + count, length)])
            }
            editor.undo()
            XCTAssertEqual(Array(editor.string.utf16), Array(("a " + word).utf16))
            XCTAssertEqual(bolds(editor), [at(2, length)])
        }
    }

    func testCompositionIsOneUndoStepAndKeepsItsFormatting() {
        let editor = editor("よ", bold: [at(0, 1)])
        editor.take(DesktopTextState(text: "よn", selection: at(2), marked: at(1, 1)))
        editor.take(DesktopTextState(text: "よに", selection: at(2), marked: at(1, 1)))
        editor.take(DesktopTextState(text: "よ日本", selection: at(3), marked: at(1, 2)))
        XCTAssertEqual(editor.markedRange(), at(1, 2))
        editor.take(DesktopTextState(text: "よ日本", selection: at(3)))
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(bolds(editor), [at(0, 3)])
        editor.undo()
        XCTAssertEqual(editor.string, "よ")
        XCTAssertFalse(editor.canUndo)
        editor.redo()
        XCTAssertEqual(editor.string, "よ日本")
        XCTAssertEqual(bolds(editor), [at(0, 3)])
    }

    func testACancelledCompositionLeavesNoUndoStep() {
        let editor = editor("a")
        editor.take(DesktopTextState(text: "ak", selection: at(2), marked: at(1, 1)))
        editor.take(DesktopTextState(text: "a", selection: at(1)))
        XCTAssertEqual(editor.string, "a")
        XCTAssertFalse(editor.canUndo)
    }

    func testACancelledCompositionBringsBackTheTextItReplaced() {
        let editor = editor("a aaa a", bold: [at(2, 3)]), start = DesktopTextState(text: "a aaa a", selection: at(2, 3))
        editor.setMarkedText("x", selectedRange: at(1), replacementRange: at(0, 7))
        XCTAssertTrue(editor.take(start))
        for (preedit, length) in [("k", 1), ("かな", 2), ("a", 1)] {
            editor.take(DesktopTextState(text: "a \(preedit) a", selection: at(2 + length), marked: at(2, length)))
            XCTAssertFalse(editor.take(DesktopTextState(text: "a  a", selection: at(2))))
            XCTAssertEqual(editor.state, start)
            editor.setMarkedText(preedit, selectedRange: at(length), replacementRange: at(NSNotFound))
            editor.setMarkedText("", selectedRange: at(0), replacementRange: at(NSNotFound))
            XCTAssertEqual(editor.state, start)
        }
        XCTAssertEqual(bolds(editor), [at(2, 3)])
        XCTAssertFalse(editor.canUndo)
    }

    func testUndoDuringCompositionReturnsToTheTextBeforeIt() {
        let editor = editor("a")
        editor.take(DesktopTextState(text: "akan", selection: at(4), marked: at(1, 3)))
        editor.undo()
        XCTAssertEqual(editor.state, DesktopTextState(text: "a", selection: at(1)))
        XCTAssertFalse(editor.canRedo)
    }

    func testUndoRestoresFormattingAndSelection() {
        let editor = editor("one two", bold: [at(4, 3)])
        editor.take(DesktopTextState(text: "one two", selection: at(0, 7)))
        editor.take(DesktopTextState(text: "x", selection: at(1)))
        XCTAssertEqual(bolds(editor), [])
        editor.undo()
        XCTAssertEqual(editor.state, DesktopTextState(text: "one two", selection: at(0, 7)))
        XCTAssertEqual(bolds(editor), [at(4, 3)])
    }

    func testAFormattingChangeWithoutNewTextCanBeUndone() {
        let editor = editor("word")
        editor.replaceText(in: at(0, 4), with: NSAttributedString(string: "word", attributes: [Self.bold: true]))
        XCTAssertEqual(bolds(editor), [at(0, 4)])
        editor.undo()
        XCTAssertEqual(bolds(editor), [])
        editor.redo()
        XCTAssertEqual(bolds(editor), [at(0, 4)])
    }

    func testANewEditDropsTheRedoSteps() {
        let editor = editor()
        editor.insertText("a", replacementRange: at(NSNotFound))
        editor.undo()
        XCTAssertTrue(editor.canRedo)
        editor.insertText("b", replacementRange: at(NSNotFound))
        XCTAssertFalse(editor.canRedo)
    }

    private func type(_ text: String, in editor: DesktopTextEditor) {
        for character in text {
            let caret = editor.selectedRange().location, value = (editor.string as NSString).replacingCharacters(in: at(caret), with: String(character))
            editor.take(DesktopTextState(text: value, selection: at(caret + character.utf16.count)))
        }
    }

    private func undoSteps(_ editor: DesktopTextEditor) -> [String] {
        var steps: [String] = []
        while editor.canUndo {
            editor.undo()
            steps.append(editor.string)
        }
        return steps
    }

    func testTypedCharactersAreOneUndoStep() {
        let editor = editor("so ", bold: [at(0, 2)])
        type("aaa cafe\u{301} 👍🏼 ok", in: editor)
        editor.undo()
        XCTAssertEqual(editor.state, DesktopTextState(text: "so ", selection: at(3)))
        XCTAssertEqual(bolds(editor), [at(0, 2)])
        XCTAssertFalse(editor.canUndo)
        editor.redo()
        XCTAssertEqual(editor.string, "so aaa cafe\u{301} 👍🏼 ok")
        type("!", in: editor)
        XCTAssertEqual(undoSteps(editor), ["so aaa cafe\u{301} 👍🏼 ok", "so "])
    }

    func testALongDraftCanBeUndoneToItsStart() {
        let editor = editor("draft: ")
        type(String(repeating: "word ", count: 100), in: editor)
        XCTAssertEqual(undoSteps(editor), ["draft: "])
    }

    func testDeletedCharactersAreTheirOwnUndoStep() {
        let editor = editor()
        type("one 👍🏼", in: editor)
        for text in ["one ", "one"] { editor.take(DesktopTextState(text: text, selection: at(text.utf16.count))) }
        type("s", in: editor)
        XCTAssertEqual(undoSteps(editor), ["one", "one 👍🏼", ""])
    }

    func testDeletedWordsAreOneUndoStep() {
        let editor = editor("one two three")
        for text in ["one two ", "one ", "one"] { editor.take(DesktopTextState(text: text, selection: at(text.utf16.count))) }
        editor.undo()
        XCTAssertEqual(editor.state, DesktopTextState(text: "one two three", selection: at(13)))
        XCTAssertFalse(editor.canUndo)
        editor.redo()
        XCTAssertEqual(editor.string, "one")
    }

    func testLinesPastesAndReplacementsAreSeparateUndoSteps() {
        let editor = editor()
        type("ab\ncd", in: editor)
        editor.take(DesktopTextState(text: "ab\ncd pasted", selection: at(12)))
        type("!", in: editor)
        editor.take(DesktopTextState(text: "ab\ncd pasted!", selection: at(0, 2)))
        editor.take(DesktopTextState(text: "x\ncd pasted!", selection: at(1)))
        type("yz", in: editor)
        editor.take(DesktopTextState(text: "xyw\ncd pasted!", selection: at(3)))
        XCTAssertEqual(undoSteps(editor), ["xyz\ncd pasted!", "ab\ncd pasted!", "ab\ncd pasted", "ab\ncd", "ab\n", "ab", ""])
    }

    func testMovingTheCaretEndsTheUndoStep() {
        let editor = editor()
        type("ab", in: editor)
        editor.take(DesktopTextState(text: "ab", selection: at(0)))
        editor.take(DesktopTextState(text: "ab", selection: at(2)))
        type("cd", in: editor)
        editor.setSelectedRange(at(1))
        type("x", in: editor)
        XCTAssertEqual(undoSteps(editor), ["abcd", "ab", ""])
    }

    func testCompositionsAndChangesFromCodeEndTheUndoStep() {
        let editor = editor()
        type("a", in: editor)
        editor.take(DesktopTextState(text: "ak", selection: at(2), marked: at(1, 1)))
        editor.take(DesktopTextState(text: "aか", selection: at(2)))
        type("b", in: editor)
        editor.insertText("c", replacementRange: at(NSNotFound))
        type("d", in: editor)
        XCTAssertEqual(undoSteps(editor), ["aかbc", "aかb", "aか", "a", ""])
    }

    func testARegisteredActionMovesBetweenUndoAndRedo() {
        let editor = editor()
        var value = 1
        func set(_ new: Int) {
            let old = value
            value = new
            editor.registerUndo(named: nil) { set(old) }
        }
        set(2)
        editor.undo()
        XCTAssertEqual(value, 1)
        editor.redo()
        XCTAssertEqual(value, 2)
        editor.undo()
        XCTAssertEqual(value, 1)
        XCTAssertFalse(editor.canUndo)
    }

    func testARefusedChangeLeavesTheTextAlone() {
        let editor = editor("a"), host = Host()
        (editor.host, host.refused) = (host, "!")
        XCTAssertFalse(editor.take(DesktopTextState(text: "a!", selection: at(2))))
        XCTAssertEqual(editor.string, "a")
        XCTAssertFalse(editor.canUndo)
        XCTAssertEqual(host.texts, 0)
        XCTAssertTrue(editor.take(DesktopTextState(text: "ab", selection: at(2))))
        XCTAssertEqual(host.texts, 1)
    }

    func testAFilteredSelectionIsReportedToTheWindow() {
        let editor = editor("hello"), host = Host()
        (editor.host, host.limit) = (host, 3)
        XCTAssertFalse(editor.take(DesktopTextState(text: "hello", selection: at(4))))
        XCTAssertEqual(editor.selectedRange(), at(3))
        XCTAssertEqual(host.selections, 1)
    }

    func testHistoryChangesCanBeHeldBack() {
        let editor = editor()
        editor.insertText("a", replacementRange: at(NSNotFound))
        editor.allowsHistoryChanges = { false }
        editor.undo()
        XCTAssertEqual(editor.string, "a")
        editor.allowsHistoryChanges = nil
        editor.undo()
        XCTAssertEqual(editor.string, "")
    }

    func testOnlyChangesFromCodeAreSentToTheWindow() {
        let editor = editor()
        var sent = 0
        editor.onProgrammaticChange = { sent += 1 }
        editor.take(DesktopTextState(text: "a", selection: at(1)))
        XCTAssertEqual(sent, 0)
        editor.insertText("b", replacementRange: at(NSNotFound))
        editor.setSelectedRange(at(0))
        editor.undo()
        XCTAssertEqual(sent, 3)
    }

    func testTheHostDecidesWhichFormattingGoesOn() {
        let editor = editor()
        editor.inherits = { attributes, inside in inside ? attributes : attributes.filter { $0.key != Self.link } }
        editor.reset(NSAttributedString(string: "link", attributes: [Self.link: "a", Self.bold: true]), selection: at(4))
        XCTAssertEqual(Set(editor.typingAttributes.keys), [Self.bold])
        editor.setSelectedRange(at(2))
        XCTAssertEqual(Set(editor.typingAttributes.keys), [Self.bold, Self.link])
    }

    func testTypingAfterADeletionTakesTheFormattingAtTheCaret() {
        for (text, bold, kept, expected) in [("one two", at(4, 3), "one ", []), ("one two", at(0, 3), "one", [at(0, 4)]), ("one", at(0, 3), "", [])] {
            let editor = editor(text, bold: [bold])
            editor.take(DesktopTextState(text: kept, selection: at(kept.utf16.count)))
            type("x", in: editor)
            XCTAssertEqual(bolds(editor), expected, text)
            editor.undo()
            editor.undo()
            XCTAssertEqual(bolds(editor), [bold], text)
            editor.redo()
            type("x", in: editor)
            XCTAssertEqual(bolds(editor), expected, text)
        }
    }

    func testTypingOverASelectionTakesTheFormattingBeforeIt() {
        for (selection, text, expected) in [(at(4, 3), "one x", []), (at(5, 2), "one tx", [at(4, 2)]), (at(0, 7), "x", [])] {
            let editor = editor("one two", bold: [at(4, 3)])
            editor.setSelectedRange(selection)
            editor.take(DesktopTextState(text: text, selection: at(text.utf16.count)))
            XCTAssertEqual(bolds(editor), expected, text)
            editor.undo()
            XCTAssertEqual(editor.state, DesktopTextState(text: "one two", selection: selection))
            XCTAssertEqual(bolds(editor), [at(4, 3)])
        }
    }

    func testALinkGrowsOnlyFromTheInside() {
        let whole = [at(0, 10), at(10, 3)]
        for (selection, expected) in [(at(3), whole), (at(6), whole), (at(0), [at(1, 9), at(10, 3)]), (at(9), [at(0, 9), at(10, 3)]), (at(12), [at(0, 9), at(9, 3)]), (at(9, 3), [at(0, 9)]), (at(0, 9), [at(0, 1), at(1, 3)])] {
            let editor = DesktopTextEditor(), text = NSMutableAttributedString(string: "to me now by", attributes: [Self.link: "b"])
            editor.inherits = { attributes, inside in inside ? attributes : attributes.filter { $0.key != Self.link } }
            text.addAttribute(Self.link, value: "a", range: at(0, 9))
            text.addAttribute(Self.bold, value: true, range: at(3, 3))
            editor.reset(text, selection: selection)
            editor.take(DesktopTextState(text: (editor.string as NSString).replacingCharacters(in: selection, with: "x"), selection: at(selection.location + 1)))
            let typed = editor.attributedString()
            var links: [NSRange] = []
            typed.enumerateAttribute(Self.link, in: at(0, typed.length)) { value, range, _ in if value != nil { links.append(range) } }
            XCTAssertEqual(links, expected, "\(selection)")
        }
    }

    func testAChosenTypingStyleIsUsedUntilTheCaretMoves() {
        let editor = editor("a")
        editor.typingAttributes = [Self.bold: true]
        editor.take(DesktopTextState(text: "ab", selection: at(2)))
        editor.take(DesktopTextState(text: "abc", selection: at(3)))
        XCTAssertEqual(bolds(editor), [at(1, 2)])
        editor.take(DesktopTextState(text: "abc", selection: at(1)))
        XCTAssertTrue(editor.typingAttributes.isEmpty)
    }

    func testRangesOutsideTheTextAreCut() {
        let editor = editor("ab")
        editor.setSelectedRange(at(9, 9))
        XCTAssertEqual(editor.selectedRange(), at(2))
        editor.insertText("c", replacementRange: at(1, 50))
        XCTAssertEqual(editor.string, "ac")
        editor.take(DesktopTextState(text: "ac", selection: at(40), marked: at(1, 50)))
        XCTAssertEqual(editor.markedRange(), at(1, 1))
    }
}
