import EditorTextGeometry
import XCTest

final class AccessibilityTextMapTests: XCTestCase {
    func testHitReturnsWholeCharacterAtEveryUTF16Offset() {
        let map = AccessibilityTextMap(regions: [(8, "A😀e\u{301}👩‍💻")])
        for (location, length) in [(0, 1), (1, 2), (3, 2), (5, 5)] {
            for index in location..<(location + length) {
                XCTAssertEqual(map.characterRange(forGlobal: 8 + index), NSRange(location: location, length: length))
            }
        }
        XCTAssertEqual(map.characterRange(forGlobal: 18), NSRange(location: 10, length: 0))
    }

    func testParagraphSeparatorsAndSelectionUseFlatUTF16Offsets() {
        let map = AccessibilityTextMap(regions: [(4, "😀"), (12, ""), (18, "B")])
        XCTAssertEqual(map.text, "😀\n\nB")
        XCTAssertEqual(map.lines, [NSRange(location: 0, length: 2), NSRange(location: 3, length: 0), NSRange(location: 4, length: 1)])
        XCTAssertEqual(map.characterRange(forGlobal: 6), NSRange(location: 2, length: 1))
        XCTAssertEqual(map.characterRange(forGlobal: 12), NSRange(location: 3, length: 1))
        XCTAssertEqual(map.characterRange(forGlobal: 18), NSRange(location: 4, length: 1))
        XCTAssertEqual(map.flatRange(forGlobal: 19, 5), NSRange(location: 1, length: 4))
        XCTAssertEqual((0...5).map(map.globalIndex(forFlat:)), [4, 5, 6, 12, 18, 19])
        XCTAssertEqual(AccessibilityTextMap(regions: []).characterRange(forGlobal: 0), NSRange(location: 0, length: 0))
    }
}
