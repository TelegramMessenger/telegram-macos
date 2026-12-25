import XCTest
#if os(macOS)
import AppKit
#else
import Foundation
import LoomCore
#endif
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class BlockBoxTests: AppKitTestCase {
    func test_emptyParagraphAndBullet_reserveOneTypedLine() {
        let mapper = AttributedStringMapper()
        for list in [nil, ListMembership(marker: .bullet)] {
            let heights = [[], [TextRun(text: "x")]].map {
                BlockBox(paragraph: ParagraphBlock(id: BlockID("e"), list: list, runs: $0), mapper: mapper, width: 300).height
            }
            XCTAssertEqual(heights[0], heights[1], accuracy: 0.5)
        }
    }

    func test_buildsAndRoundTripsParagraph() {
        let p = ParagraphBlock(id: BlockID("p1"), style: .heading2, runs: [
            TextRun(text: "Hi "),
            TextRun(text: "bold", attributes: CharacterAttributes(bold: true)),
        ])
        let box = BlockBox(paragraph: p, mapper: AttributedStringMapper(), width: 300)
        XCTAssertEqual(box.length, 7)
        XCTAssertGreaterThan(box.height, 0)
        let out = box.currentParagraph()
        XCTAssertEqual(out.style, .heading2)
        XCTAssertEqual(out.runs.map(\.text).joined(), "Hi bold")
        XCTAssertTrue(out.runs.last?.attributes.bold ?? false)
    }

    func test_applyDisplayOverride_changesOnlyTheDisplay() throws {
        for (alignment, bold) in [(TextAlignment.center, false), (.left, true), (.left, false)] {
            let mapper = AttributedStringMapper()
            let box = BlockBox(paragraph: ParagraphBlock(id: BlockID("p"), runs: [TextRun(text: "Hi")]), mapper: mapper, width: 200)
            func attribute<T>(_ key: NSAttributedString.Key) throws -> T {
                try XCTUnwrap(box.layout.attributedString.attribute(key, at: 0, effectiveRange: nil) as? T)
            }
            #if os(macOS)
            let before: NSFont = try attribute(.font)
            box.applyDisplayOverride(alignment: alignment, forceBold: bold, mapper: mapper)
            let after: NSFont = try attribute(.font), style: NSParagraphStyle = try attribute(.paragraphStyle)
            XCTAssertEqual(style.alignment, alignment == .center ? .center : .left)
            XCTAssertEqual(box.currentParagraph().paragraph.alignment, .natural)
            XCTAssertEqual(after.fontDescriptor.symbolicTraits.contains(.bold), bold)
            XCTAssertEqual(before.pointSize, after.pointSize)
            #else
            let before = try XCTUnwrap(LoomFont.stored(box.layout.attributedString.attribute(.font, at: 0, effectiveRange: nil)))
            box.applyDisplayOverride(alignment: alignment, forceBold: bold, mapper: mapper)
            let after = try XCTUnwrap(LoomFont.stored(box.layout.attributedString.attribute(.font, at: 0, effectiveRange: nil)))
            XCTAssertEqual(box.displayParagraphAttributes.alignment, alignment)
            XCTAssertNotNil(box.layout.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil))
            XCTAssertEqual(box.currentParagraph().paragraph.alignment, .natural)
            XCTAssertEqual(after.isBold, bold)
            XCTAssertEqual(before.pointSize, after.pointSize)
            #endif
        }
    }
}
