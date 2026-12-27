import Foundation
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageRightToLeftListTests: XCTestCase {
    private func markers(_ layout: InstantPageV2Layout) -> [CGRect] {
        layout.items.compactMap { if case let .listMarker(marker) = $0 { marker.frame } else { nil } }
    }

    private func markersAndLines(_ layout: InstantPageV2Layout) throws -> [(marker: CGRect, line: CGRect)] {
        let markers = markers(layout)
        let lines = try layout.items.compactMap { item -> CGRect? in
            guard case let .text(text) = item else { return nil }
            let line = try XCTUnwrap(text.textItem.lines.first)
            return text.textItem.alignedLineFrame(line).offsetBy(dx: text.frame.minX, dy: text.frame.minY)
        }
        XCTAssertEqual(markers.count, lines.count)
        return Array(zip(markers, lines)).map { (marker: $0.0, line: $0.1) }
    }

    private func list(_ texts: [String], ordered: Bool = false, asBlocks: Bool = true) -> InstantPageBlock {
        .list(items: texts.map { text in
            asBlocks ? .blocks([.paragraph(.plain(text))], nil, nil) : .text(.plain(text), nil, nil)
        }, ordered: ordered)
    }

    func testHebrewBlockItemsPutTheirMarkersAndTextOnTheRight() throws {
        for ordered in [false, true] {
            let pairs = try markersAndLines(instantPageTestLayout([list(["שלום עולם", "פריט שני"], ordered: ordered)]))
            XCTAssertEqual(pairs.count, 2)
            for pair in pairs {
                XCTAssertGreaterThanOrEqual(pair.marker.minX, pair.line.maxX)
                XCTAssertGreaterThan(pair.line.minX, 160)
                XCTAssertGreaterThan(pair.marker.minX, 280)
            }
        }
    }

    func testRightToLeftMessagesMirrorListsOfAnyText() throws {
        let pairs = try markersAndLines(instantPageTestLayout([list(["One", "Two"])], rtl: true))
        XCTAssertEqual(pairs.count, 2)
        for pair in pairs {
            XCTAssertGreaterThanOrEqual(pair.marker.minX, pair.line.maxX)
            XCTAssertGreaterThan(pair.marker.minX, 280)
        }
    }

    func testListsTakeTheirDirectionFromTheFirstLetter() throws {
        let pairs = try markersAndLines(instantPageTestLayout([list(["English note،", "Say שלום"])]))
        XCTAssertEqual(pairs.count, 2)
        for pair in pairs {
            XCTAssertLessThanOrEqual(pair.marker.maxX, pair.line.minX)
            XCTAssertLessThan(pair.marker.minX, 40)
        }
        let rightToLeft = try markersAndLines(instantPageTestLayout([list(["1. שלום", "פריט"])]))
        XCTAssertEqual(rightToLeft.count, 2)
        for pair in rightToLeft {
            XCTAssertGreaterThan(pair.marker.minX, 280)
        }
    }

    private func nested(_ depth: Int) -> InstantPageBlock {
        (1 ..< depth).reduce(list(["פריט"])) { inner, _ in .list(items: [.blocks([inner], nil, nil)], ordered: false) }
    }

    func testNestedListsAreLaidOutAtOnce() {
        let start = Date()
        XCTAssertEqual(markers(instantPageTestLayout(Array(repeating: nested(16), count: 50))).count, 800)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testListsNestedTooDeeplyAreLeftToThePlainText() {
        let done = expectation(description: "layout")
        let blocks = [nested(500)]
        let thread = Thread {
            XCTAssertTrue(instantPageTestLayout(blocks).items.isEmpty)
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 10)
    }

    func testLeftToRightListsKeepTheirMarkersOnTheLeft() throws {
        for asBlocks in [true, false] {
            let pairs = try markersAndLines(instantPageTestLayout([list(["One", "Two"], asBlocks: asBlocks)]))
            XCTAssertEqual(pairs.count, 2)
            for pair in pairs {
                XCTAssertLessThanOrEqual(pair.marker.maxX, pair.line.minX)
                XCTAssertLessThan(pair.marker.minX, 40)
            }
        }
    }

    func testOrderedListKeepsExplicitNumbersAndLegacyChecklistMarkers() {
        let list = InstantPageBlock.list(items: [
            .text(.plain("First"), "17", nil), .text(.plain("Blank number"), nil, nil),
            .blocks([.paragraph(.plain("Legacy task"))], markdownTaskListCheckedNumber, nil),
            .text(.plain("Explicit task"), markdownTaskListCheckedNumber, false)
        ], ordered: true)
        let markers = instantPageTestLayout([list]).items.compactMap { item -> String? in
            guard case let .listMarker(marker) = item else { return nil }
            switch marker.kind {
            case .bullet: return "bullet"
            case let .number(label): return label
            case let .checklist(checked, _): return checked ? "checked" : "unchecked"
            }
        }
        XCTAssertEqual(markers, ["17.", " ", "checked", "unchecked"])
    }

    func testBulletsCenterOnTheXHeightOfTheFirstLine() throws {
        let nested: InstantPageBlock = .list(items: [.blocks([.paragraph(.plain("Child item"))], nil, nil)], ordered: false)
        let block: InstantPageBlock = .list(items: [
            .blocks([.paragraph(.plain("Short item"))], nil, nil),
            .blocks([.paragraph(.plain("A long item that keeps going until it has to wrap onto a second line of the message bubble"))], nil, nil),
            .blocks([.paragraph(.plain("短条目"))], nil, nil),
            .blocks([.paragraph(.plain("Parent")), nested], nil, nil)
        ], ordered: false)
        let result = instantPageTestLayout([block])
        let markers = markers(result).sorted { $0.minY < $1.minY }
        let texts = result.items.compactMap { item -> InstantPageV2TextItem? in
            if case let .text(text) = item { return text }
            return nil
        }.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(markers.count, 5)
        XCTAssertEqual(texts.count, 5)
        for (marker, text) in zip(markers, texts) {
            let line = try XCTUnwrap(text.textItem.lines.first)
            let font = try XCTUnwrap(text.textItem.text.span(at: line.range.location)?.font)
            let baseline = text.frame.minY + line.frame.maxY
            XCTAssertEqual(marker.midY, baseline - font.xHeight / 2.0, accuracy: 1.01)
        }
    }
}
