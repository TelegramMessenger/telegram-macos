import Colors
import XCTest
#if os(macOS)
import AppKit
#else
import Foundation
#endif
import PlatformServices
@testable import RichTextEditorViews
@testable import RichTextEditorCore

@available(macOS 12, *)
final class SyntaxHighlightTests: XCTestCase {
    private let red = PlatformColor(red: 1, green: 0, blue: 0)
    private let blue = PlatformColor(red: 0, green: 0, blue: 1)
    final class StubHighlighter {
        private(set) var requests: [(language: String, text: String)] = []
        private var pending: [([RichTextSyntaxToken]?) -> Void] = []

        func provider(_ language: String, _ text: String, _ completion: @escaping ([RichTextSyntaxToken]?) -> Void) {
            self.requests.append((language, text))
            self.pending.append(completion)
        }

        func answerAll(with tokens: [RichTextSyntaxToken]?) {
            let pending = self.pending
            self.pending = []
            for completion in pending { completion(tokens) }
        }
    }

    private func makeCanvas(_ blocks: [Block], stub: StubHighlighter) -> DocumentCanvasSession {
        let canvas = DocumentCanvasSession()
        canvas.syntaxHighlightDebounceInterval = 0
        canvas.syntaxHighlighter = { language, text, completion in stub.provider(language, text, completion) }
        canvas.setBlocks(blocks, width: 320)
        return canvas
    }

    private func settle(_ interval: TimeInterval = 0.1) {
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
    }

    func test_eligibilityAndDebounceCoalescing() {
        let stub = StubHighlighter()
        let canvas = makeCanvas([
            codeBlock("a", language: nil, "let x = 1"),
            codeBlock("b", language: "  ", "let x = 1"),
            codeBlock("c", language: "swift", ""),
            codeBlock("d", language: "Swift", "valid"),
        ], stub: stub)
        settle()
        XCTAssertEqual(canvas.boxes.count, 4)
        XCTAssertEqual(stub.requests.count, 1)
        XCTAssertEqual(stub.requests.first?.language, "swift")
        XCTAssertEqual(stub.requests.first?.text, "valid")

        let stub2 = StubHighlighter()
        let c2 = makeCanvas([codeBlock("c", language: "swift", "")], stub: stub2)
        settle(); stub2.answerAll(with: [])
        c2.setCaret(global: c2.boxes[0].textStart)
        c2.commitText("a"); c2.commitText("b"); c2.commitText("c")
        settle()
        XCTAssertEqual(stub2.requests.count, 1)
        XCTAssertEqual(stub2.requests.first?.text, "abc")
    }

    func test_cachingFailureRetryAndEviction() {
        let stub = StubHighlighter()
        let canvas = makeCanvas([codeBlock("c", language: "brainfuck", "+++")], stub: stub)
        settle(); stub.answerAll(with: [])
        XCTAssertFalse(canvas.syntaxHighlightCache.isEmpty)
        canvas.scheduleSyntaxHighlightPass(); settle()
        XCTAssertEqual(stub.requests.count, 1)
        let box = canvas.boxes[0] as! CodeBlockBox
        XCTAssertEqual(PlatformColor.attribute(box.layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)),
                       box.mapper.appearance.defaultForeground)
        canvas.setBlocks([para("p", "x")], width: 320); settle()
        XCTAssertTrue(canvas.syntaxHighlightCache.isEmpty)

        let stub2 = StubHighlighter()
        let c2 = makeCanvas([codeBlock("c", language: "swift", "let x = 1")], stub: stub2)
        settle(); XCTAssertEqual(stub2.requests.count, 1)
        stub2.answerAll(with: nil)
        XCTAssertTrue(c2.syntaxHighlightCache.isEmpty)
        XCTAssertTrue(c2.inFlightSyntaxHighlightSpecs.isEmpty)
        c2.scheduleSyntaxHighlightPass(); settle()
        XCTAssertEqual(stub2.requests.count, 2)
        stub2.answerAll(with: [RichTextSyntaxToken(range: NSRange(location: 0, length: 3), color: red)])
        XCTAssertEqual(PlatformColor.attribute((c2.boxes[0] as! CodeBlockBox).layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)), red)
    }

    func test_tokenApplicationIdempotencyRepaintsModelPurityAndStaleRejection() {
        let stub = StubHighlighter()
        let canvas = makeCanvas([codeBlock("c", language: "Swift", "let x = 1")], stub: stub)
        settle()
        let beforeRepaint = canvas.codeHighlightRepaintCount
        let tokens = [RichTextSyntaxToken(range: NSRange(location: 0, length: 3), color: red)]
        stub.answerAll(with: tokens)
        let box = canvas.boxes[0] as! CodeBlockBox
        XCTAssertEqual(PlatformColor.attribute(box.layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)), red)
        XCTAssertNotEqual(PlatformColor.attribute(box.layout.attributedString.attribute(.foregroundColor, at: 5, effectiveRange: nil)), red)
        XCTAssertGreaterThan(canvas.codeHighlightRepaintCount, beforeRepaint)
        XCTAssertFalse(box.applySyntaxHighlight(tokens))
        let afterRepaint = canvas.codeHighlightRepaintCount
        canvas.applySyntaxHighlightsToBoxes()
        XCTAssertEqual(canvas.codeHighlightRepaintCount, afterRepaint)
        guard case let .code(model) = canvas.boxes[0].currentBlock() else { return XCTFail() }
        XCTAssertEqual(model.text, "let x = 1")
        XCTAssertEqual(model.language, "Swift")

        let stub2 = StubHighlighter()
        let c2 = makeCanvas([codeBlock("c", language: "swift", "abc")], stub: stub2)
        settle()
        let b2 = c2.boxes[0] as! CodeBlockBox
        XCTAssertFalse(b2.applySyntaxHighlight([
            RichTextSyntaxToken(range: NSRange(location: 0, length: 1), color: red),
            RichTextSyntaxToken(range: NSRange(location: 2, length: 99), color: red),
        ]))
        XCTAssertNotEqual(PlatformColor.attribute(b2.layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)), red)
    }

    func test_paletteTokenFollowsEveryColorItReads() {
        let red = PlatformColor(red: 1, green: 0, blue: 0), green = PlatformColor(red: 0, green: 1, blue: 0)
        var appearance = EditorAppearance.default
        appearance.isDark = false
        appearance.defaultForeground = red
        appearance.secondaryForeground = green
        appearance.linkColor = red
        appearance.codeAccent = nil
        appearance.codeLanguageText = green
        appearance.inlineCodeBackground = PlatformColor(red: 0, green: 0, blue: 0, alpha: 0.5)
        XCTAssertEqual(richTextSyntaxPaletteToken(appearance), [
            "light", "1.0000/0.0000/0.0000/1.0000", "0.0000/1.0000/0.0000/1.0000", "1.0000/0.0000/0.0000/1.0000",
            "-", "0.0000/1.0000/0.0000/1.0000", "0.0000/0.0000/0.0000/0.5000",
        ].joined(separator: "|"))
    }

    func test_appearanceChangeInvalidatesPaletteAndIdenticalAppearanceReusesCache() {
        let stub = StubHighlighter()
        let canvas = makeCanvas([codeBlock("c", language: "swift", "let x = 1")], stub: stub)
        settle()
        stub.answerAll(with: [RichTextSyntaxToken(range: NSRange(location: 0, length: 3), color: red)])
        for _ in 0 ..< 3 { canvas.editorAppearance = EditorAppearance(); settle() }
        XCTAssertEqual(stub.requests.count, 1)

        var dark = EditorAppearance.default
        dark.isDark = true
        dark.defaultForeground = .white
        canvas.editorAppearance = dark
        XCTAssertEqual(PlatformColor.attribute((canvas.boxes[0] as! CodeBlockBox).layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)), red)
        XCTAssertEqual(stub.requests.count, 1)

        settle()
        XCTAssertEqual(stub.requests.count, 2)
        stub.answerAll(with: [RichTextSyntaxToken(range: NSRange(location: 0, length: 3), color: blue)])
        XCTAssertEqual(PlatformColor.attribute((canvas.boxes[0] as! CodeBlockBox).layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil)), blue)

        let stub2 = StubHighlighter()
        let c2 = makeCanvas([codeBlock("c", language: "brainfuck", "+++")], stub: stub2)
        settle(); stub2.answerAll(with: [])
        c2.editorAppearance = dark
        settle(); XCTAssertEqual(stub2.requests.count, 2)
        stub2.answerAll(with: [])
        c2.scheduleSyntaxHighlightPass(); settle()
        XCTAssertEqual(stub2.requests.count, 2)
    }
}
