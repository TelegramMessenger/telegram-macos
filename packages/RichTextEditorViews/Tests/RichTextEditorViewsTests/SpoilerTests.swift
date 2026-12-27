import Colors
import Foundation
import LoomNavigation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
import RichTextEditorCore
import struct RichTextEditorCore.Document
@testable import RichTextEditorViews

@available(macOS 12, *)
final class SpoilerTests: AppKitTestCase {
    func testForwardAndReadBack() {
        let mapper = AttributedStringMapper()
        var ca = CharacterAttributes(); ca.spoiler = true
        let dict = mapper.attributes(for: ca, style: .body)
        XCTAssertEqual(dict[.rtSpoiler] as? Bool, true)
        XCTAssertTrue(mapper.characterAttributes(from: dict).spoiler)
    }

    func testHiddenEmojiAndFormulasStayHidden() {
        let view = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let runs = [
            TextRun(text: "\u{FFFC}", attributes: CharacterAttributes(emoji: EmojiRef(id: "7", instanceID: "a", altText: "🧪"), spoiler: true)),
            TextRun(text: "\u{FFFC}", attributes: CharacterAttributes(formula: "x", spoiler: true)),
            TextRun(text: "\u{FFFC}", attributes: CharacterAttributes(emoji: EmojiRef(id: "7", instanceID: "b", altText: "🧪"))),
            TextRun(text: "\u{FFFC}", attributes: CharacterAttributes(formula: "y")),
        ]
        view.setOutgoingBlocks([.paragraph(ParagraphBlock(id: .generate(), runs: runs))])
        guard case let .paragraph(paragraph)? = view.canvas.outgoingBlocks().first else { return XCTFail("expected paragraph") }
        XCTAssertEqual(paragraph.runs.map(\.attributes.spoiler), [true, true, false, false])
        XCTAssertEqual(paragraph.runs.map(\.attributes.formula), [nil, "x", nil, "y"])
    }

    func testToggleSpoilerSetsFlagOnSelection() {
        let view = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.document = Document(blocks: [.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "secret")]))])
        view.view.layoutSubtreeIfNeeded()
        view.makeEditorFirstResponder()
        view.selectAll()
        view.canvas.toggleSpoiler()
        guard case let .paragraph(p) = view.document.blocks[0] else { return XCTFail("expected paragraph") }
        XCTAssertTrue(p.runs.allSatisfy { $0.attributes.spoiler })
        XCTAssertFalse(p.runs.isEmpty)
    }

    func testHiddenSpoilerSurvivesEditBeforeRunWithoutCorruptingText() {
        let view = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.document = Document(blocks: [.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "secret text")]))])
        view.view.layoutSubtreeIfNeeded()
        view.makeEditorFirstResponder()
        let canvas = view.canvas

        let start = canvas.firstRenderableGlobal()
        let spoilerStart = start + 7
        let spoilerEnd = start + 11
        canvas.selectedGlobalRange = (spoilerStart, spoilerEnd)
        view.canvas.toggleSpoiler()

        canvas.setCaret(global: start)
        view.view.layoutSubtreeIfNeeded()
        canvas.syncSpoilers()

        canvas.commitText("X")

        XCTAssertEqual(canvas.text(inGlobalRange: 0, canvas.documentSizeValue), "Xsecret text",
                       "edit before a hidden spoiler run must not drop/corrupt characters")
        guard case let .paragraph(p) = view.document.blocks[0] else { return XCTFail("expected paragraph") }
        XCTAssertTrue(p.runs.contains { $0.attributes.spoiler && $0.text == "text" },
                      "the spoiler run must round-trip with spoiler == true after the edit")
    }
}

@available(macOS 12, *)
final class SpoilerOverlayTests: AppKitTestCase {
    private final class Effect: SpoilerEffect {
        let surface = LoomView(document: LoomCore.Document(nodes: [.init(kind: .spacer)]), trust: .app)
        var isRevealed = false
        var updates = 0
        var lines: [CGRect] = []
        var color: LoomColor?

        func update(size: CGSize, color: LoomColor, lineRects: [CGRect], wordRects: [CGRect]) {
            updates += 1
            lines = lineRects
            self.color = color
        }

        func dissolve() {
            isRevealed = true
            surface.removeFromSuperview()
        }
    }

    private func hidden(_ text: String) -> TextRun {
        var attributes = CharacterAttributes()
        attributes.spoiler = true
        return TextRun(text: text, attributes: attributes)
    }

    private func canvas() -> DocumentCanvasSession {
        let view = DocumentCanvasSession()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        view.spoilerEffectProvider = { _ in Effect() }
        return view
    }

    func testTypingAndFormattingFindSpoilersInLateParagraphsAndQuoteAuthors() throws {
        let view = canvas()
        let paragraphs = (0 ..< 50).map { index in
            Block.paragraph(ParagraphBlock(id: BlockID("p\(index)"), runs: [TextRun(text: "ordinary text")]))
        }
        view.setBlocks(paragraphs, width: 400)
        view.moveCaretToEnd()
        view.commitText("!")
        XCTAssertFalse(view.documentHasSpoilers)
        let end = view.head
        view.selectedGlobalRange = (end - 4, end - 1)
        view.toggleSpoiler()
        XCTAssertTrue(view.documentHasSpoilers)
        XCTAssertEqual(view.spoilerDustViews.count, 1)
        view.toggleSpoiler()
        XCTAssertFalse(view.documentHasSpoilers)
        XCTAssertTrue(view.spoilerDustViews.isEmpty)

        let quote = PullQuote(id: BlockID("quote"), runs: [TextRun(text: "Visible")], author: [hidden("Author")])
        view.setBlocks(paragraphs + [.pullQuote(quote)], width: 400)
        view.setCaret(global: view.firstRenderableGlobal())
        view.commitText("New ")
        XCTAssertTrue(view.documentHasSpoilers)
        let key = try XCTUnwrap(view.spoilerDustViews.keys.first)
        XCTAssertEqual(key.region, .author(BlockID("quote")))
    }

    func testQuoteAndAttributionKeepSeparateCoversWhenTheCaretMoves() throws {
        let view = canvas()
        let id = BlockID("quote")
        view.setBlocks([.pullQuote(PullQuote(id: id, runs: [hidden("Hidden quote")], author: [hidden("Author")]))], width: 400)
        view.layoutSubtreeIfNeeded()
        let covers = view.spoilerDustViews.values.sorted { $0.effect.surface.frame.minY < $1.effect.surface.frame.minY }
        XCTAssertEqual(covers.count, 2)
        let quote = try XCTUnwrap(covers.first?.effect as? Effect)
        let author = try XCTUnwrap(covers.last?.effect as? Effect)
        XCTAssertLessThan(quote.surface.frame.maxY, author.surface.frame.minY)
        let updates = author.updates
        view.setCaret(global: view.firstRenderableGlobal() + 1)
        XCTAssertTrue(quote.isRevealed)
        XCTAssertFalse(author.isRevealed)
        XCTAssertEqual(author.updates, updates)
        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === author)
    }

    func testThemeChangeRecolorsStationaryCoverWithoutRestartingIt() throws {
        let view = canvas()
        view.editorAppearance = EditorAppearance { $0.spoilerCoverColor = .red }
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [hidden("Hidden")])], width: 400)
        view.layoutSubtreeIfNeeded()
        let effect = try XCTUnwrap(view.spoilerDustViews.values.first?.effect as? Effect)
        XCTAssertEqual(effect.color, PlatformColor.red.cgColor)
        let frame = effect.surface.frame
        view.editorAppearance = EditorAppearance { $0.spoilerCoverColor = .blue }
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === effect)
        XCTAssertEqual(effect.surface.frame, frame)
        XCTAssertEqual(effect.color, PlatformColor.blue.cgColor)
    }

    func testLastLineGrowsWithinUnchangedCoverBounds() throws {
        let view = canvas()
        func setLastLine(_ line: String) {
            view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [hidden("The widest line\n" + line)])], width: 400)
            view.layoutSubtreeIfNeeded()
        }
        setLastLine("x")
        let effect = try XCTUnwrap(view.spoilerDustViews.values.first?.effect as? Effect)
        let frame = effect.surface.frame
        let width = try XCTUnwrap(effect.lines.last).width
        setLastLine("xxxx")
        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === effect)
        XCTAssertEqual(effect.surface.frame, frame)
        XCTAssertGreaterThan(try XCTUnwrap(effect.lines.last).width, width)
        let updates = effect.updates
        view.syncSpoilers()
        XCTAssertEqual(effect.updates, updates)
    }

    func testRevealingFirstRunKeepsSecondCoverAndClearingRemovesBoth() throws {
        let view = canvas()
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [hidden("First"), TextRun(text: " "), hidden("Second")])], width: 400)
        view.layoutSubtreeIfNeeded()
        let covers = view.spoilerDustViews.values.sorted { $0.effect.surface.frame.minX < $1.effect.surface.frame.minX }
        XCTAssertEqual(covers.count, 2)
        let second = try XCTUnwrap(covers.last?.effect as? Effect)
        view.setCaret(global: view.firstRenderableGlobal() + 1)
        XCTAssertEqual(view.spoilerDustViews.count, 1)
        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === second)
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Visible")])], width: 400)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(second.isRevealed)
        XCTAssertTrue(view.spoilerDustViews.isEmpty)
    }

    func testCaretAtEitherEdgeRevealsOnlyThatRunAndRangeSelectionHidesBoth() {
        let view = canvas()
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "ab"), hidden("one"), TextRun(text: "  "), hidden("two")])], width: 400)
        view.layoutSubtreeIfNeeded()
        let start = view.firstRenderableGlobal()
        let runs = [2...5, 7...10]
        for offset in [0, 1, 2, 4, 5, 6, 7, 10, 9, 8, 6, 2, 1] {
            view.setCaret(global: start + offset)
            let expected = runs.indices.filter { !runs[$0].contains(offset) }
            XCTAssertEqual(view.spoilerDustViews.keys.map(\.runIndex).sorted(), expected)
        }
        view.setCaret(global: start + 4)
        view.setSelectionHead(global: start + 5)
        XCTAssertEqual(view.spoilerDustViews.count, 2)
        view.setSelectionHead(global: start + 9)
        XCTAssertEqual(view.spoilerDustViews.count, 2)
        view.setSelectionHead(global: start + 4)
        XCTAssertEqual(view.spoilerDustViews.keys.map(\.runIndex), [1])
    }

    func testTypingBeforeSpoilerRepositionsExistingCoverBeforeLayout() throws {
        let view = canvas()
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Before "), hidden("secret")])], width: 400)
        view.layoutSubtreeIfNeeded()
        view.setCaret(global: view.firstRenderableGlobal())
        let effect = try XCTUnwrap(view.spoilerDustViews.values.first?.effect)
        let x = effect.surface.frame.minX
        view.commitText("New ")
        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === effect)
        XCTAssertGreaterThan(effect.surface.frame.minX, x)
    }

    func testAClickOnACoverReachesTheTextAndRevealsIt() throws {
        let view = canvas()
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Before "), hidden("secret")])], width: 400)
        let window = hostInWindow(view)
        view.setCaret(global: view.firstRenderableGlobal())
        view.layoutSubtreeIfNeeded()
        let cover = try XCTUnwrap(view.spoilerDustViews.values.first?.effect as? Effect), frame = cover.surface.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertTrue(view.view.hitTest(point) === view.view)
        XCTAssertTrue(view.handlePointer(pointerEvent(.mouseDown, at: view.view.convert(point, to: nil), in: window)))
        XCTAssertTrue(cover.isRevealed)
    }

    func testShiftingSpoilerDownMovesFrameWithoutRestartingEffect() throws {
        let view = canvas()
        view.setParagraphs([
            ParagraphBlock(id: BlockID("p1"), runs: [TextRun(text: "Top line")]),
            ParagraphBlock(id: BlockID("p2"), runs: [hidden("secret")])
        ], width: 400)
        view.layoutSubtreeIfNeeded()
        let effect = try XCTUnwrap(view.spoilerDustViews.values.first?.effect as? Effect)
        let initialMinY = effect.surface.frame.minY
        let updatesBefore = effect.updates

        view.setCaret(global: view.boxes[0].textStart)
        view.insertNewline(nil)
        view.layoutSubtreeIfNeeded()

        XCTAssertTrue(view.spoilerDustViews.values.first?.effect === effect)
        XCTAssertGreaterThan(effect.surface.frame.minY, initialMinY)
        XCTAssertEqual(effect.updates, updatesBefore)
    }

    func testPlainDocumentKeepsOverlaysLazyAndCachedSpoilerAndEmojiGeometryInvalidateOnEditsAndResize() throws {
        let view = DocumentCanvasSession()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.setParagraphs([ParagraphBlock(id: BlockID("plain"), runs: [TextRun(text: "Hello world")])], width: 400)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.view.subviews.isEmpty)

        var emojiAttrs = CharacterAttributes()
        emojiAttrs.emoji = EmojiRef(id: "e1", instanceID: "i1", altText: "😀")
        view.emojiLayerProvider = { _, _ in EditorEmojiLayer(SimpleLayer()) }
        view.setParagraphs([
            ParagraphBlock(id: BlockID("mixed"), runs: [
                TextRun(text: "Prefix "),
                hidden("long hidden secret text that wraps"),
                TextRun(text: " "),
                TextRun(text: "\u{FFFC}", attributes: emojiAttrs)
            ])
        ], width: 400)
        view.layoutSubtreeIfNeeded()
        let dustView = try XCTUnwrap(view.spoilerDustViews.values.first)
        let wideFrame = dustView.canvasFrame
        let emojiView = try XCTUnwrap(view.emojiLayers["i1"])
        let wideEmojiOrigin = emojiView.canvasFrame.origin

        view.frame = CGRect(x: 0, y: 0, width: 120, height: 400)
        view.setParagraphsWidthIfNeeded(120)
        view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(dustView.canvasFrame.height, wideFrame.height)
        XCTAssertNotEqual(emojiView.canvasFrame.origin, wideEmojiOrigin)

        let order = try [view.emojiOverlay, view.spoilerOverlay, view.mediaBlockHost].map { try XCTUnwrap(view.view.subviews.firstIndex(of: $0)) }
        XCTAssertEqual(order, order.sorted())
    }
}
