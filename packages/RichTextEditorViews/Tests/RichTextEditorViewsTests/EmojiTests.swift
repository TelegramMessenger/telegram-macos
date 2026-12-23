import AppKit
import XCTest
import RichTextEditorCore
@testable import RichTextEditorViews

@available(macOS 12, *)
final class EmojiTests: XCTestCase {
    private final class CountingLayer: CALayer {
        var frameWrites = 0
        var visibilityWrites = 0
        override var frame: CGRect {
            didSet { frameWrites += 1 }
        }
        override var isHidden: Bool {
            didSet { visibilityWrites += 1 }
        }
    }

    func testEmojiLayoutOnlyWritesChangedPlacementAndVisibility() throws {
        let view = DocumentCanvasSession()
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "123", instanceID: "first", altText: "👋")
        let host = CountingLayer()
        var created = 0
        view.emojiLayerProvider = { _, _ in
            created += 1
            return EditorEmojiLayer(host)
        }
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "\u{FFFC}", attributes: attributes)])], width: 320)
        view.frame = NSMakeRect(0, 0, 320, 120)
        view.layoutSubtreeIfNeeded()
        let initial = try XCTUnwrap(view.emojiLayers["first"]?.canvasFrame)
        XCTAssertEqual(host.frame, initial)
        XCTAssertFalse(host.isHidden)
        host.frameWrites = 0
        host.visibilityWrites = 0
        view.syncEmojiViews()
        view.cullEmojiLayers()
        XCTAssertEqual(host.frameWrites, 0)
        XCTAssertEqual(host.visibilityWrites, 0)
        view.setCaret(global: view.boxes[0].textStart)
        view.commitText("Hello ")
        view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.frame.minX, initial.minX)
        XCTAssertEqual(host.frame, view.emojiLayers["first"]?.canvasFrame)
        view.view.bounds.origin.y = 500
        view.cullEmojiLayers()
        view.cullEmojiLayers()
        XCTAssertTrue(host.isHidden)
        view.view.bounds.origin.y = 0
        view.cullEmojiLayers()
        XCTAssertFalse(host.isHidden)
        XCTAssertEqual(host.visibilityWrites, 2)
        XCTAssertEqual(created, 1)
    }

    func testDirectEmojiLayerKeepsAttachmentGeometryAndTextSelection() throws {
        let frame = NSRect(x: 0, y: 0, width: 320, height: 120)
        let direct = RichTextEditorView(frame: frame)
        let plain = RichTextEditorView(frame: frame)
        let artwork = CALayer()
        weak var attachedTo: NSView?
        var playback: [Bool] = []
        direct.registerEmojiLayerProvider { _, _ in
            EditorEmojiLayer(artwork, hosted: { attachedTo = $0?.appKitView }, setPlayable: { playback.append($0) })
        }
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "123", instanceID: "emoji", altText: "👋")
        let paragraph = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hello "), TextRun(text: "\u{FFFC}", attributes: attributes)])
        for editor in [direct, plain] {
            editor.document = Document(blocks: [.paragraph(paragraph)])
            editor.layoutSubtreeIfNeeded()
            editor.selectAll()
        }

        let emojiFrame = try XCTUnwrap(direct.canvas.emojiLayers["emoji"]?.canvasFrame)
        XCTAssertEqual(artwork.frame, emojiFrame)
        XCTAssertTrue(artwork.superlayer === direct.canvas.emojiOverlay.layer)
        XCTAssertTrue(attachedTo === direct.canvas.emojiOverlay)
        XCTAssertTrue(direct.canvas.emojiOverlay.subviews.isEmpty)
        XCTAssertNil(direct.canvas.emojiOverlay.hitTest(NSPoint(x: emojiFrame.midX, y: emojiFrame.midY)))
        XCTAssertEqual(direct.canvas.view.accessibilitySelectedText(), plain.canvas.view.accessibilitySelectedText())
        XCTAssertEqual(direct.canvas.view.accessibilitySelectedTextRange(), plain.canvas.view.accessibilitySelectedTextRange())
        XCTAssertEqual(playback, [false])
        direct.insertText("Hello")
        direct.layoutSubtreeIfNeeded()
        XCTAssertNil(artwork.superlayer)
        XCTAssertNil(attachedTo)
    }

    func testForwardMapProducesAttachment() {
        let mapper = AttributedStringMapper()
        var ca = CharacterAttributes()
        ca.emoji = EmojiRef(id: "e1", instanceID: "i1", altText: "😀")
        let dict = mapper.attributes(for: ca, style: .body)
        XCTAssertEqual(EmojiTextAttachment.attribute(dict[.attachment])?.ref.id, "e1")
    }

    func testReadBackRecoversRef() {
        let mapper = AttributedStringMapper()
        let dict: [NSAttributedString.Key: Any] = [
            .attachment: EmojiTextAttachment(ref: EmojiRef(id: "e1", instanceID: "i1"), scale: 1.0).attribute
        ]
        XCTAssertEqual(mapper.characterAttributes(from: dict).emoji?.id, "e1")
    }

    func testInsertEmojiPlacesSingleObjectReplacementChar() {
        let view = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.document = Document(blocks: [.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "hi")]))])
        view.layoutSubtreeIfNeeded()
        view.makeEditorFirstResponder()
        view.registerEmojiLayerProvider { _, _ in EditorEmojiLayer(CALayer()) }
        view.selectAll()
        view.insertEmoji(id: "e1", altText: "😀")
        guard case let .paragraph(p) = view.document.blocks[0] else { return XCTFail("expected paragraph") }
        let emojiRuns = p.runs.filter { $0.attributes.emoji != nil }
        XCTAssertEqual(emojiRuns.count, 1)
        XCTAssertEqual(emojiRuns.first?.text, "\u{FFFC}")
    }

    func testScrollingRevealsInitiallyCulledEmojiView() throws {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        let host = CountingLayer()
        editor.registerEmojiLayerProvider { _, _ in EditorEmojiLayer(host) }
        var blocks: [Block] = []
        for i in 0..<25 {
            blocks.append(.paragraph(ParagraphBlock(id: BlockID("p\(i)"), runs: [TextRun(text: "Paragraph \(i) line text")])))
        }
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "777", instanceID: "bottom-emoji", altText: "🔥")
        blocks.append(.paragraph(ParagraphBlock(id: BlockID("last"), runs: [TextRun(text: "\u{FFFC}", attributes: attributes)])))
        editor.document = Document(blocks: blocks)
        editor.layoutSubtreeIfNeeded()
        let scrollView = try XCTUnwrap(editor.canvas.view.enclosingScrollView)
        scrollView.tile()
        editor.canvas.cullEmojiLayers()

        XCTAssertGreaterThan(scrollView.documentVisibleRect.height, 50)
        XCTAssertTrue(host.isHidden)
        let emojiFrame = try XCTUnwrap(editor.canvas.emojiLayers["bottom-emoji"]?.canvasFrame)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, emojiFrame.minY - 20)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        XCTAssertTrue(scrollView.documentVisibleRect.intersects(emojiFrame))
        XCTAssertFalse(host.isHidden)
    }

    func testCopyAndPasteCustomEmojiRendersBothEmojiViewsIndependently() throws {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.registerEmojiLayerProvider { _, _ in EditorEmojiLayer(CALayer()) }
        var attrs = CharacterAttributes()
        attrs.emoji = EmojiRef(id: "heart-id", instanceID: "orig-inst", altText: "❤️")
        let p = ParagraphBlock(id: BlockID("p1"), runs: [
            TextRun(text: "Hi "),
            TextRun(text: "\u{FFFC}", attributes: attrs)
        ])
        editor.document = Document(blocks: [.paragraph(p)])
        editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.canvas.emojiLayers.count, 1)

        editor.selectAll()
        let copied = editor.canvas.selectedFragment()
        let endPos = editor.canvas.boxes[0].textStart + editor.canvas.boxes[0].textLength
        editor.canvas.setCaret(global: endPos)
        editor.canvas.insertFragment(copied)
        editor.layoutSubtreeIfNeeded()

        XCTAssertEqual(editor.canvas.emojiLayers.count, 2)
        let frames = editor.canvas.emojiLayers.values.map(\.canvasFrame)
        guard frames.count == 2 else { return }
        XCTAssertNotEqual(frames[0].minX, frames[1].minX)
    }
}
