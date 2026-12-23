import XCTest
import Foundation
import LoomCore
import LoomAppKit; import Colors
@testable import InputTextView

final class LoomInputControlMeasureTests: XCTestCase {
    private let font = LoomFont.normal(.text)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func fresh(_ text: String, width: CGFloat, font: LoomFont) -> CGFloat {
        if text.isEmpty {
            return LoomTypesetter.containerSize(NSAttributedString(string: "", attributes: [.font: font]), width: 10000).height
        }
        return LoomTypesetter.containerSize(NSAttributedString(string: text, attributes: [.font: font]), width: width).height
    }

    private func assertMatches(_ text: String, width: CGFloat, font: LoomFont? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let font = font ?? self.font
        XCTAssertEqual(LoomInputControl.textHeight(text, width: width, font: font), fresh(text, width: width, font: font), "\(text.debugDescription) at \(width)", file: file, line: line)
    }

    private func typeText(_ start: String, _ typed: String, width: CGFloat, font: LoomFont? = nil, file: StaticString = #filePath, line: UInt = #line) -> String {
        var text = start
        assertMatches(text, width: width, font: font, file: file, line: line)
        for character in typed {
            text.append(character)
            assertMatches(text, width: width, font: font, file: file, line: line)
            assertMatches(text, width: width, font: font, file: file, line: line)
        }
        return text
    }

    private func backspace(_ start: String, width: CGFloat, font: LoomFont? = nil, file: StaticString = #filePath, line: UInt = #line) {
        var text = start
        while !text.isEmpty {
            text.removeLast()
            assertMatches(text, width: width, font: font, file: file, line: line)
        }
    }

    func testTypingALongNameThroughWrappedLinesAndBackMatchesFreshLayout() {
        let width: CGFloat = 140
        let typed = typeText("Alice", String(repeating: "e", count: 200), width: width)
        XCTAssertGreaterThan(fresh(typed, width: width, font: font), fresh("Alice", width: width, font: font) * 3)
        backspace(typed, width: width)
    }

    func testTypingWordsWrapsAtTheSameKeystrokesAsFreshLayout() {
        for width in stride(from: CGFloat(60), through: 260, by: 7.25) {
            let typed = typeText("", "The quick brown fox jumps over the lazy dog, then types a much longer surname here", width: width)
            backspace(typed, width: width)
        }
    }

    func testFractionalWidthsAroundEveryWrapPointMatchFreshLayout() {
        let text = "Bartholomew Montgomery-Fitzgerald the Third of Somewhere"
        for width in stride(from: CGFloat(80), through: 200, by: 0.5) {
            _ = typeText("", text, width: width)
        }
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
        for _ in 0..<3 {
            assertMatches(base, width: width)
            assertMatches(text, width: width)
        }
    }

    func testSameTextAtANewWidthOrFontMatchesFreshLayout() {
        let text = typeText("", "Margaret Hildegard Ottoline Featherstonehaugh-Cholmondeley", width: 160)
        for width: CGFloat in [160, 161, 159.5, 120, 300, 40, 160] {
            assertMatches(text, width: width)
        }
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
            assertMatches(first, width: width)
            assertMatches(second, width: width)
            assertMatches(first, width: width + 40)
            assertMatches(second, width: width + 40)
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
            let typed = typeText("", String(repeating: "W", count: 60) + String(repeating: "i", count: 60), width: width)
            backspace(typed, width: width)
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
        for _ in 0..<2 {
            assertMatches(composed, width: width)
            assertMatches(decomposed, width: width)
            assertMatches(composed as NSString as String, width: width)
            assertMatches(NSMutableString(string: decomposed) as String, width: width)
        }
    }

    func testOffMainMeasureMatchesMain() {
        let width: CGFloat = 125
        let texts = ["Alice" + String(repeating: "e", count: 80), "Константин Константинопольский Константинович", "word word word word word word word"]
        let expected = texts.map { fresh($0, width: width, font: font) }
        for text in texts {
            _ = LoomInputControl.textHeight(text, width: width, font: font)
        }
        let done = expectation(description: "off main")
        var measured: [CGFloat] = []
        let font = self.font
        DispatchQueue.global(qos: .userInitiated).async {
            measured = texts.map { LoomInputControl.textHeight($0, width: width, font: font) }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(measured, expected)
    }
}
