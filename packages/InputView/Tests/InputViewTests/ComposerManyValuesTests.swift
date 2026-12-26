import Foundation
import XCTest
@testable import ChatInputText

final class ComposerManyValuesTests: XCTestCase {
    private struct Dice {
        var state: UInt64

        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % sides
        }

        mutating func range(_ length: Int) -> Range<Int> {
            let lower = roll(length)
            return lower ..< lower + 1 + roll(length - lower)
        }
    }

    private let kinds: [ChatTextInputStyle] = [.url, .mention, .date, .pre]

    private func attribute(_ kind: Int, _ range: Range<Int>, _ value: Int) -> ChatTextInputAttribute {
        switch kind {
        case 0: return .url(range, "https://telegram.org/\(value)")
        case 1: return .uid(range, Int64(value))
        case 2: return .date(range, Int32(value))
        default: return .pre(range, "\(value)")
        }
    }

    private func value(_ attribute: ChatTextInputAttribute) -> String? {
        switch attribute {
        case let .url(_, url): return String(url.dropFirst(21))
        case let .uid(_, id): return "\(id)"
        case let .date(_, date, _): return "\(date)"
        case let .pre(_, language): return language
        default: return nil
        }
    }

    func testTheLastValueOfALetterWins() {
        for seed in 1 ... 400 {
            var dice = Dice(state: UInt64(seed)), attributes: [ChatTextInputAttribute] = []
            let length = 4 + dice.roll(40)
            var letters = Array(repeating: [String?](repeating: nil, count: length), count: kinds.count)
            for _ in 0 ..< dice.roll(16) {
                let kind = dice.roll(kinds.count), range = dice.range(length), value = dice.roll(4)
                attributes.append(attribute(kind, range, value))
                for index in range { letters[kind][index] = "\(value)" }
            }
            var result = Array(repeating: [String?](repeating: nil, count: length), count: kinds.count)
            for attribute in chatTextInputNormalizedAttributes(attributes, length: length) {
                guard let kind = kinds.firstIndex(where: { $0.matches(attribute) }) else { return XCTFail("seed \(seed)") }
                for index in attribute.range {
                    XCTAssertTrue(result[kind][index] == nil || result[kind][index] == value(attribute), "seed \(seed)")
                    result[kind][index] = value(attribute)
                }
            }
            XCTAssertEqual(result, letters, "seed \(seed)")
        }
    }

    func testCodeInALineStaysOutsideOfCodeBlocks() {
        for seed in 1 ... 400 {
            var dice = Dice(state: UInt64(seed)), attributes: [ChatTextInputAttribute] = []
            let length = 4 + dice.roll(40)
            var code = Set<Int>(), blocks = Set<Int>()
            for _ in 0 ..< dice.roll(16) {
                let range = dice.range(length)
                if dice.roll(2) == 0 {
                    attributes.append(.code(range))
                    code.formUnion(range)
                } else {
                    attributes.append(.pre(range, "\(dice.roll(3))"))
                    blocks.formUnion(range)
                }
            }
            var pieces: [Range<Int>] = []
            for case let .code(range) in chatTextInputNormalizedAttributes(attributes, length: length) { pieces.append(range) }
            XCTAssertEqual(Set(pieces.joined()), code.subtracting(blocks), "seed \(seed)")
            for (first, second) in zip(pieces, pieces.dropFirst()) { XCTAssertLessThan(first.upperBound, second.lowerBound, "seed \(seed)") }
        }
    }

    func testAStyleIsRemovedOnlyWhenEveryLetterHasIt() {
        for seed in 1 ... 400 {
            var dice = Dice(state: UInt64(seed)), attributes: [ChatTextInputAttribute] = []
            let length = 2 + dice.roll(12)
            var bold = Set<Int>(), emoji = Set<Int>()
            for id in 0 ..< dice.roll(7) {
                let range = dice.range(length)
                if dice.roll(3) == 0 {
                    attributes.append(.animated(range, "\(id)", Int64(id), nil, nil))
                    emoji.formUnion(range)
                } else {
                    attributes.append(.bold(range))
                    bold.formUnion(range)
                }
            }
            let selection = dice.range(length)
            let state = Updated_ChatTextInputState(string: String(repeating: "a", count: length), attributes: attributes, selectionRange: selection)
            let result = chatTextInputAddFormattingAttribute(state, style: .bold)
            let letters = Set(selection).subtracting(emoji)
            let removes = (letters.isEmpty ? Set(selection) : letters).isSubset(of: bold)
            let found = result.attributes.reduce(into: Set<Int>()) { if case let .bold(range) = $1 { $0.formUnion(range) } }
            XCTAssertEqual(found, removes ? bold.subtracting(selection) : bold.union(selection), "seed \(seed)")
        }
    }
}
