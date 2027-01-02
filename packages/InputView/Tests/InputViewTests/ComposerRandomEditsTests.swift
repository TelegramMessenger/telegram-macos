import Foundation
import XCTest
@testable import ChatInputText

private struct Dice {
    var state: UInt64

    mutating func roll(_ sides: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % sides
    }
}

final class ComposerRandomEditsTests: XCTestCase {
    private struct Letters: Equatable {
        var pieces: [(text: String, marks: Set<Int>)] = []

        var string: String { pieces.map(\.text).joined() }
        var marks: [Set<Int>] { pieces.flatMap { Array(repeating: $0.marks, count: $0.text.utf16.count) } }

        func offset(_ index: Int) -> Int { pieces[..<index].reduce(0) { $0 + $1.text.utf16.count } }

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.string.utf8.elementsEqual(rhs.string.utf8) && lhs.marks == rhs.marks }
    }

    private let styles: [ChatTextInputStyle] = [.bold, .italic, .strikethrough, .underline, .spoiler]
    private let alphabet = ["a", "Z", " ", "\n", "7", ".", "ж", "ש", "漢", "e\u{301}", "😀", "👨‍👩‍👧", "🇩🇪", "\u{200D}", "\r\n"]

    private func marks(_ attributes: [ChatTextInputAttribute], length: Int) -> [Set<Int>] {
        var result = Array(repeating: Set<Int>(), count: length)
        for attribute in attributes {
            guard let style = styles.firstIndex(where: { $0.matches(attribute) }) else {
                XCTFail("An edit made up \(attribute)")
                continue
            }
            guard attribute.range.lowerBound >= 0, attribute.range.upperBound <= length, !attribute.range.isEmpty else {
                XCTFail("\(attribute.range) is outside of 0 ..< \(length)")
                continue
            }
            for index in attribute.range { result[index].insert(style) }
        }
        return result
    }

    func testAnEditInsideASurrogatePairMovesTheMarksBehindItByItsLength() {
        let state = Updated_ChatTextInputState(string: "a😀bc", attributes: [.bold(3 ..< 5)])
        let edited = state.replacingCharacters(in: 2 ..< 3, with: "xy")
        XCTAssertEqual(edited.length, 6)
        XCTAssertEqual(edited.attributes, [.bold(4 ..< 6)])
        XCTAssertTrue(edited.string.utf16.suffix(4).elementsEqual("xybc".utf16))
    }

    func testEveryValueComesBackOnItsOwnLetters() {
        let attributes: [ChatTextInputAttribute] = [
            .code(0 ..< 9), .url(2 ..< 6, "a"), .url(0 ..< 4, "b"), .url(6 ..< 8, "a"), .uid(0 ..< 3, 8), .uid(3 ..< 5, 7), .uid(5 ..< 8, 7),
            .date(1 ..< 4, 6), .date(4 ..< 6, 5), .date(6 ..< 8, 5), .pre(0 ..< 2, "swift"), .pre(2 ..< 5, "c"), .pre(5 ..< 6, "c"), .bold(0 ..< 6)
        ]
        let marks: [ChatTextInputAttribute] = [
            .pre(0 ..< 2, "swift"), .pre(2 ..< 6, "c"), .code(6 ..< 9), .uid(0 ..< 3, 8), .uid(3 ..< 8, 7),
            .url(0 ..< 4, "b"), .url(4 ..< 8, "a"), .date(1 ..< 4, 6), .date(4 ..< 8, 5)
        ]
        XCTAssertEqual(chatTextInputNormalizedAttributes(attributes, length: 9), [.bold(0 ..< 6)] + marks)
        XCTAssertEqual(chatTextInputNormalizedAttributes([], length: 9), [])
        let results: [(Range<Int>, [ChatTextInputAttribute])] = [(2 ..< 5, [.bold(0 ..< 2), .bold(5 ..< 6)]), (4 ..< 8, [.bold(0 ..< 8)]), (2 ..< 2, [.bold(0 ..< 6)])]
        for (selection, bold) in results {
            let state = Updated_ChatTextInputState(string: "abcdefghi", attributes: attributes, selectionRange: selection)
            XCTAssertEqual(chatTextInputAddFormattingAttribute(state, style: .bold).attributes, bold + marks)
        }
    }

    func testRandomEditsMatchLettersThatCarryTheirOwnMarks() throws {
        for seed in 1 ... 150 {
            var dice = Dice(state: UInt64(seed)), letters = Letters(), state = Updated_ChatTextInputState()
            for step in 0 ..< 40 {
                let first = dice.roll(letters.pieces.count + 1), second = dice.roll(letters.pieces.count + 1)
                let from = min(first, second), to = max(first, second), range = letters.offset(from) ..< letters.offset(to)
                if dice.roll(3) == 0, from < to {
                    let mark = dice.roll(styles.count), isWhole = letters.pieces[from ..< to].allSatisfy { $0.marks.contains(mark) }
                    if isWhole {
                        state = state.removing(styles[mark], in: range)
                    } else {
                        state = state.adding(try XCTUnwrap(styles[mark].attribute(range)))
                    }
                    for index in from ..< to {
                        if isWhole { letters.pieces[index].marks.remove(mark) } else { letters.pieces[index].marks.insert(mark) }
                    }
                } else {
                    var inserted = Letters()
                    let marks = Set((0 ..< dice.roll(3)).map { _ in dice.roll(styles.count) })
                    for _ in 0 ..< dice.roll(6) { inserted.pieces.append((alphabet[dice.roll(alphabet.count)], marks)) }
                    let length = inserted.string.utf16.count
                    let fragment = Updated_ChatTextInputState(string: inserted.string, attributes: marks.compactMap { styles[$0].attribute(0 ..< length) })
                    state = state.replacing(range, with: fragment)
                    letters.pieces.replaceSubrange(from ..< to, with: inserted.pieces)
                    XCTAssertEqual(state.selectionRange, range.lowerBound + length ..< range.lowerBound + length)
                }
                let place = "seed \(seed), step \(step)"
                XCTAssertTrue(state.string.utf8.elementsEqual(letters.string.utf8), place)
                XCTAssertEqual(marks(state.attributes, length: state.length), letters.marks, place)
            }
            let stored = chatInputStateText(state.string, attributes: state.attributes)
            XCTAssertEqual(marks(chatTextAttributes(from: stored), length: stored.length), letters.marks, "storage, seed \(seed)")
            let decoded = try JSONDecoder().decode(ChatTextInputState.self, from: JSONEncoder().encode(state.textInputState()))
            XCTAssertEqual(decoded.textInputState(), state, "coding, seed \(seed)")
        }
    }
}
