import XCTest
import Foundation
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlMeasureTests: XCTestCase {
    private let font = LoomFont.normal(.text)

    private func fresh(_ text: String, width: CGFloat, font: LoomFont) -> CGFloat {
        LoomTypesetter.Text(text, font: font).containerSize(width: text.isEmpty ? 10000 : width).height
    }

    private func assertMatches(_ text: String, width: CGFloat, font: LoomFont? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let font = font ?? self.font
        XCTAssertEqual(LoomInputControl.textHeight(text, width: width, font: font), fresh(text, width: width, font: font), "\(text.debugDescription) at \(width)", file: file, line: line)
    }

    @discardableResult private func typeText(_ start: String, _ typed: String, width: CGFloat, font: LoomFont? = nil, erases: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> String {
        var text = start
        assertMatches(text, width: width, font: font, file: file, line: line)
        for character in typed {
            text.append(character)
            assertMatches(text, width: width, font: font, file: file, line: line)
            assertMatches(text, width: width, font: font, file: file, line: line)
        }
        for length in (erases ? 0 ..< text.count : 0 ..< 0).reversed() { assertMatches(String(text.prefix(length)), width: width, font: font, file: file, line: line) }
        return text
    }

    func testTypingALongNameThroughWrappedLinesAndBackMatchesFreshLayout() {
        let width: CGFloat = 140
        let typed = typeText("Alice", String(repeating: "e", count: 200), width: width, erases: true)
        XCTAssertGreaterThan(fresh(typed, width: width, font: font), fresh("Alice", width: width, font: font) * 3)
    }

    func testTypingWordsWrapsAtTheSameKeystrokesAsFreshLayout() {
        for width in stride(from: CGFloat(60), through: 260, by: 7.25) {
            typeText("", "The quick brown fox jumps over the lazy dog, then types a much longer surname here", width: width, erases: true)
        }
    }

    func testFractionalWidthsAroundEveryWrapPointMatchFreshLayout() {
        let text = "Bartholomew Montgomery-Fitzgerald the Third of Somewhere"
        for width in stride(from: CGFloat(80), through: 200, by: 0.5) { typeText("", text, width: width) }
    }

    func testMidTextEditsAndRepeatedTextMatchFreshLayout() {
        let width: CGFloat = 150
        let base = typeText("", "Alexander Konstantinopolsky Wolfeschlegelsteinhausen", width: width)
        var text = base
        for (offset, character) in "inserted ".enumerated() {
            text.insert(character, at: text.index(text.startIndex, offsetBy: 10 + offset))
            assertMatches(text, width: width)
        }
        for _ in 0..<12 {
            text.remove(at: text.index(text.startIndex, offsetBy: 4))
            assertMatches(text, width: width)
        }
        for text in [base, text, base, text, base, text] { assertMatches(text, width: width) }
    }

    func testSameTextAtANewWidthOrFontMatchesFreshLayout() {
        let text = typeText("", "Margaret Hildegard Ottoline Featherstonehaugh-Cholmondeley", width: 160)
        for width: CGFloat in [160, 161, 159.5, 120, 300, 40, 160] { assertMatches(text, width: width) }
        let fonts: [LoomFont] = [.normal(.text), .normal(13), .systemFont(ofSize: 15, weight: .medium), .systemFont(ofSize: 17, weight: .bold), .normal(.text)]
        for font in fonts {
            assertMatches(text, width: 160, font: font)
            _ = typeText(text, " and more words to wrap", width: 160, font: font)
        }
    }

    func testInterleavedFieldsAndAPrefixMatchFreshLayout() {
        let width: CGFloat = 130
        var first = "Christopher"
        var second = "@"
        for (a, b) in zip("ababab Wolfeschlegelsteinhausen Bergerdorff", "username_with_a_rather_long_tail_and_more") {
            first.append(a)
            second.append(b)
            for width in [width, width + 40] { [first, second].forEach { assertMatches($0, width: width) } }
        }
    }

    func testTrailingSpacesAndNewlinesMatchFreshLayout() {
        let width: CGFloat = 110
        let spaced = typeText("Alice Cooper", String(repeating: " ", count: 40) + "x", width: width)
        _ = typeText(spaced, "   y   z", width: width)
        let broken = typeText("first line\n", "second line keeps going past the edge", width: width)
        _ = typeText(broken + "\n", "", width: width)
        _ = typeText("ends with newline\n", "\n\nmore", width: width)
        _ = typeText("tab\tseparated", "\tvalues\tthat\twrap\taround", width: width)
    }

    func testALongUnbrokenWordMatchesFreshLayout() {
        for width: CGFloat in [70, 95.5, 180] {
            typeText("", String(repeating: "W", count: 60) + String(repeating: "i", count: 60), width: width, erases: true)
        }
    }

    func testNonASCIIAndEmojiMatchFreshLayout() {
        let width: CGFloat = 120
        _ = typeText("", "Константин Константинопольский", width: width)
        _ = typeText("Alexander Alexandrovich ", "Константинопольский", width: width)
        _ = typeText("Alexander Alexandrovich Konstantinov", "😀👍🏽🇺🇿 family 👨‍👩‍👧", width: width)
        _ = typeText("مرحبا بالعالم ", "Hello world wrapping text", width: width)
        _ = typeText("Rene Rene Rene Rene Rene Rene Rene Rene", "e\u{301} cafe\u{301}", width: width)
        _ = typeText("日本語のテキスト", "を長く入力します日本語のテキスト", width: width)
    }

    func testRandomPrintableASCIITypingMatchesFreshLayout() {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 $()/-.,:;!?'\"@#%&*+=_[]{}<>|~`^")
        for width: CGFloat in [72, 101.5, 133, 187.25, 240] {
            for _ in 0..<4 {
                var text = ""
                for _ in 0..<(60 + next(140)) {
                    text.append(alphabet[next(alphabet.count)])
                    assertMatches(text, width: width)
                    assertMatches(text, width: width)
                    if next(9) == 0 {
                        text.removeLast()
                        assertMatches(text, width: width)
                    }
                }
            }
        }
    }

    func testCanonicallyEqualTextsAreMeasuredByTheirOwnCharacters() {
        let width: CGFloat = 90
        let composed = String(repeating: "Ren\u{E9} Cl\u{E9}ment ", count: 6)
        let decomposed = String(repeating: "Rene\u{301} Cle\u{301}ment ", count: 6)
        XCTAssertEqual(composed, decomposed)
        let texts = [composed, decomposed, composed as NSString as String, NSMutableString(string: decomposed) as String]
        for text in texts + texts { assertMatches(text, width: width) }
    }

    func testOffMainMeasureMatchesMain() {
        let width: CGFloat = 125
        let texts = ["Alice" + String(repeating: "e", count: 80), "Константин Константинопольский Константинович", "word word word word word word word"]
        let font = self.font, expected = texts.map { fresh($0, width: width, font: font) }
        texts.forEach { _ = LoomInputControl.textHeight($0, width: width, font: font) }
        let done = expectation(description: "off main")
        var measured: [CGFloat] = []
        DispatchQueue.global(qos: .userInitiated).async {
            measured = texts.map { LoomInputControl.textHeight($0, width: width, font: font) }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(measured, expected)
    }
}
