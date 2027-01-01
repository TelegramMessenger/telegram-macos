import CaptionText
import Foundation
import LoomCore
import LoomUI
import XCTest

private extension Value {
    var asRecord: LoomRecord? {
        guard case let .record(record) = self else { return nil }
        return record
    }
}

final class CaptionPanelTests: XCTestCase {
    private typealias Format = LoomCaptionSpans.Format

    private let font = LoomFont.systemFont(ofSize: 15)
    private let ink = LoomColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)

    private func content(_ text: String, _ marks: [(String, Format)] = []) -> LoomCaptionContent {
        LoomCaptionContent(LoomCaptionSpans(spans: [.init(text, font: font, color: ink)], formats: marks.map { ((text as NSString).range(of: $0.0), $0.1) }))
    }

    private func quoted(_ text: String) -> LoomCaptionSection {
        LoomCaptionSection(content(text, [(text, .quote(TextViewBlockQuoteData(id: 1, colors: .init(main: ink), collapsable: true)))]), font: font)
    }

    private func words(_ word: String, _ count: Int) -> String {
        Array(repeating: word, count: count).joined(separator: " ")
    }

    func testKeysNeverComeBackAndFindTheirSection() {
        var keys = LoomCaptionPanelKeys()
        keys.renew(2)
        keys.renew(2)
        XCTAssertEqual(keys.serials, [3, 4])
        XCTAssertEqual(keys.index(textId: "caption.4"), 1)
        XCTAssertEqual(keys.index(target: LoomCaptionSectionLayout.linkTarget(serial: 3, "0")), 0)
        XCTAssertEqual(keys.index(target: LoomCaptionSectionLayout.dateTarget(serial: 4, 1)), 1)
        for target in ["", "s", "s1.0", "sx.0"] { XCTAssertNil(keys.index(target: target)) }
        keys.clear()
        XCTAssertNil(keys.index(textId: "caption.4"))
        keys.renew(1)
        XCTAssertEqual(keys.serials, [5])
    }

    func testMenuSelectionPassesOnlyBetweenSectionsOfOneKind() {
        let old = [LoomCaptionSection(content("same"), font: font), LoomCaptionSection(content("same"), font: font)]
        for section in old { _ = section.selectForMenu(NSRange(location: 0, length: 2)) }
        XCTAssertTrue(old.hasMenuSelection)
        let new = [LoomCaptionSection(content("same"), font: font), quoted("same"), LoomCaptionSection(content("same"), font: font)]
        for section in old + new { section.measure(width: 200) }
        XCTAssertEqual(old.map(\.shape.blocks.isEmpty), [true, true])
        XCTAssertEqual(new.map(\.shape.blocks.isEmpty), [true, false, true])
        new.inheritMenuSelection(from: old)
        XCTAssertEqual(new.map { $0.menuSelection?.length }, [2, nil, nil])
    }

    func testCollapsedSectionRecordsItsBlockAndFade() throws {
        let section = quoted(words("folded", 60)), plain = LoomCaptionSection(content("plain"), font: font)
        for item in [plain, section] { item.measure(width: 200) }
        XCTAssertEqual([plain, section].map(\.collapsed), [false, true])
        func record(_ item: LoomCaptionSection) throws -> LoomRecord {
            try XCTUnwrap(item.panelRecord(serial: 7, index: 1, text: [], headers: [(CGRect(x: 1, y: 2, width: 3, height: 4), NSRange(location: 0, length: 1))],
                                           spoken: "spoken") { _ in ["main": .string("ink")] }.asRecord)
        }
        let folded = try record(section)
        XCTAssertEqual(folded["height"]?.asDouble, Double(section.size.height))
        XCTAssertEqual(folded["fadeLineBottom"]?.asDouble, Double(section.shape.lines[0].frame.maxY))
        XCTAssertEqual(folded["textId"], .string("caption.7"))
        XCTAssertEqual(folded["headers"], .list([.record(["index": .int(0), "x": .double(1), "y": .double(2), "width": .double(3), "height": .double(4)])]))
        guard case let .list(blocks)? = folded["disclosureBlocks"], let block = blocks.first?.asRecord else { return XCTFail("no block") }
        XCTAssertEqual(block["main"], .string("ink"))
        XCTAssertEqual(block["header"], .null)
        XCTAssertEqual(block["width"]?.asDouble, Double(section.shape.blocks[0].frame.width))
        let open = try record(plain)
        XCTAssertEqual(open["fadeLineBottom"], .null)
        XCTAssertEqual(open["disclosureBlocks"], .list([]))
    }
}
