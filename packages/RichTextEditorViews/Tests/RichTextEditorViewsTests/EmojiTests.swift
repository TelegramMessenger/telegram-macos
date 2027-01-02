import Foundation
import LoomNavigation
import LoomUI
import XCTest
import RichTextEditorCore
import struct RichTextEditorCore.Document
@testable import RichTextEditorViews

@available(macOS 12, *)
final class EmojiTests: AppKitTestCase {
    func testEmojiLayoutOnlyWritesChangedPlacementAndVisibility() throws {
        let view = DocumentCanvasSession()
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "123", instanceID: "first", altText: "👋")
        var created = 0
        view.emojiFrameProvider = { id, _ in
            created += 1
            return EditorEmojiFrame(key: "k\(id)", mode: "loop", placeholder: true, dimensions: CGSize(width: 100, height: 60))
        }
        view.setParagraphs([ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "\u{FFFC}", attributes: attributes)])], width: 320)
        view.frame = NSMakeRect(0, 0, 320, 120)
        view.layoutSubtreeIfNeeded()
        let initial = try XCTUnwrap(view.emojiFrames["first"])
        XCTAssertGreaterThan(initial.mediaFrame.width, initial.mediaFrame.height)
        XCTAssertEqual(view.view.element(withId: "first")?.style.image, "frames:k123:loop")
        XCTAssertNotNil(view.view.element(withId: "first-p"))
        let media = try XCTUnwrap(view.view.element(withId: "first"))
        view.view.runtime.perform(action: try XCTUnwrap(media.style.onChange), on: media, arguments: [.record(["event": .string("failed")])])
        view.view.updateNow()
        XCTAssertEqual(view.view.element(withId: "first-text")?.style.text, "👋")
        let snapshot = view.lastEmojiValues
        view.syncEmojiViews()
        view.cullEmojiFrames()
        XCTAssertEqual(view.lastEmojiValues, snapshot)
        view.setCaret(global: view.boxes[0].textStart)
        view.commitText("Hello ")
        view.layoutSubtreeIfNeeded()
        let moved = try XCTUnwrap(view.emojiFrames["first"])
        XCTAssertGreaterThan(moved.canvasFrame.minX, initial.canvasFrame.minX)
        XCTAssertEqual(created, 1)
    }

    func testHostedEmojiFrameSkipsUnchangedNonDyadicFrameWrites() throws {
        let session = DocumentCanvasSession()
        session.frame = NSMakeRect(0, 0, 320, 120)
        session.view.onHostLayout = nil
        let frame = CGRect(x: 0.1, y: 1.3, width: 17.3, height: 17.3)
        let emoji = EditorEmojiFrame(key: "k123", mode: "loop")
        session.emojiFrames["first"] = HostedEmojiFrame(ref: EmojiRef(id: "123", instanceID: "first", altText: "👋"), emoji: emoji, canvasFrame: frame, mediaFrame: frame)
        session.emojiOrder = ["first"]
        session.cullEmojiFrames()
        let placed = try XCTUnwrap(session.view.runtime.value(of: "emojis"))
        XCTAssertNotEqual(placed, .list([]))
        session.view.set("emojis", .list([]))
        session.cullEmojiFrames()
        session.cullEmojiFrames()
        XCTAssertEqual(session.view.runtime.value(of: "emojis"), .list([]))

        let moved = frame.offsetBy(dx: 4, dy: 0)
        session.emojiFrames["first"] = HostedEmojiFrame(ref: EmojiRef(id: "123", instanceID: "first", altText: "👋"), emoji: emoji, canvasFrame: moved, mediaFrame: moved)
        session.cullEmojiFrames()
        let repositioned = try XCTUnwrap(session.view.runtime.value(of: "emojis"))
        XCTAssertNotEqual(repositioned, .list([]))
        XCTAssertNotEqual(repositioned, placed)
        session.view.set("emojis", .list([]))
        session.cullEmojiFrames()
        XCTAssertEqual(session.view.runtime.value(of: "emojis"), .list([]))
    }

    func testDirectEmojiFrameKeepsAttachmentGeometryAndTextSelection() throws {
        let frame = NSRect(x: 0, y: 0, width: 320, height: 120)
        let direct = RichTextEditorView(frame: frame)
        let plain = RichTextEditorView(frame: frame)
        direct.canvas.emojiFrameProvider = { id, _ in EditorEmojiFrame(key: "k\(id)", mode: "loop") }
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "123", instanceID: "emoji", altText: "👋")
        let paragraph = ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hello "), TextRun(text: "\u{FFFC}", attributes: attributes)])
        for editor in [direct, plain] {
            editor.document = Document(blocks: [.paragraph(paragraph)])
            editor.view.layoutSubtreeIfNeeded()
            editor.selectAll()
        }

        XCTAssertNotNil(direct.canvas.emojiFrames["emoji"])
        let emoji = try XCTUnwrap(direct.canvas.view.visualStyle(ofElement: "emoji"))
        XCTAssertEqual(emoji.image, "frames:k123:loop")
        XCTAssertTrue(emoji.hitThrough)
        XCTAssertEqual(emoji.accessibilityRole, "none")
        XCTAssertTrue(direct.canvas.view.subviews.isEmpty)
        XCTAssertEqual(direct.canvas.view.accessibilitySelectedText(), plain.canvas.view.accessibilitySelectedText())
        XCTAssertEqual(direct.canvas.view.accessibilitySelectedTextRange(), plain.canvas.view.accessibilitySelectedTextRange())
        direct.canvas.commitText("Hello")
        direct.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(direct.canvas.emojiFrames.isEmpty)
        XCTAssertNil(direct.canvas.view.visualStyle(ofElement: "emoji"))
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
        view.view.layoutSubtreeIfNeeded()
        view.makeEditorFirstResponder()
        view.canvas.emojiFrameProvider = { id, _ in EditorEmojiFrame(key: "k\(id)", mode: "loop") }
        view.selectAll()
        view.canvas.insertEmoji(id: "e1", altText: "😀")
        guard case let .paragraph(p) = view.document.blocks[0] else { return XCTFail("expected paragraph") }
        let emojiRuns = p.runs.filter { $0.attributes.emoji != nil }
        XCTAssertEqual(emojiRuns.count, 1)
        XCTAssertEqual(emojiRuns.first?.text, "\u{FFFC}")
    }

    func testScrollingRevealsInitiallyCulledEmojiView() throws {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        editor.canvas.emojiFrameProvider = { id, _ in EditorEmojiFrame(key: "k\(id)", mode: "loop") }
        var blocks = (0..<25).map { Block.paragraph(ParagraphBlock(id: BlockID("p\($0)"), runs: [TextRun(text: "Paragraph \($0) line text")])) }
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "777", instanceID: "bottom-emoji", altText: "🔥")
        blocks.append(.paragraph(ParagraphBlock(id: BlockID("last"), runs: [TextRun(text: "\u{FFFC}", attributes: attributes)])))
        editor.document = Document(blocks: blocks)
        let window = hostInWindow(editor.view)
        editor.view.frame.size = CGSize(width: 320, height: 120)
        editor.view.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(try XCTUnwrap(editor.canvas.scrolledRect).height, 50)
        XCTAssertNil(editor.canvas.view.visualStyle(ofElement: "bottom-emoji"))
        let emojiFrame = try XCTUnwrap(editor.canvas.emojiFrames["bottom-emoji"]?.canvasFrame)
        XCTAssertNotNil(editor.view.pageRect(id: "editor-scroll")); editor.view.scrollPage(to: max(0, emojiFrame.minY - 20), animated: false)
        editor.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(try XCTUnwrap(editor.canvas.scrolledRect).intersects(emojiFrame))
        withExtendedLifetime(window) { XCTAssertNotNil(editor.canvas.view.visualStyle(ofElement: "bottom-emoji")) }
    }

    func testCopyAndPasteCustomEmojiRendersBothEmojiViewsIndependently() throws {
        let editor = RichTextEditorView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.canvas.emojiFrameProvider = { id, _ in EditorEmojiFrame(key: "k\(id)", mode: "loop") }
        var attrs = CharacterAttributes()
        attrs.emoji = EmojiRef(id: "heart-id", instanceID: "orig-inst", altText: "❤️")
        let p = ParagraphBlock(id: BlockID("p1"), runs: [
            TextRun(text: "Hi "),
            TextRun(text: "\u{FFFC}", attributes: attrs)
        ])
        editor.document = Document(blocks: [.paragraph(p)])
        editor.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.canvas.emojiFrames.count, 1)

        editor.selectAll()
        let copied = editor.canvas.selectedFragment()
        let endPos = editor.canvas.boxes[0].textStart + editor.canvas.boxes[0].textLength
        editor.canvas.setCaret(global: endPos)
        editor.canvas.insertFragment(copied)
        editor.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(editor.canvas.emojiFrames.count, 2)
        let frames = editor.canvas.emojiFrames.values.map(\.canvasFrame)
        guard frames.count == 2 else { return }
        XCTAssertNotEqual(frames[0].minX, frames[1].minX)
    }
}
