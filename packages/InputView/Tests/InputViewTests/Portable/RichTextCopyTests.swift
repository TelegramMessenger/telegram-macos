import Foundation
import PlatformServices
import XCTest
@testable import InputView
#if canImport(ChatInputText)
@testable import ChatInputText
#endif
#if canImport(AppKit)
import AppKit
#endif

final class RichTextCopyTests: XCTestCase {
    private typealias Marks = [(range: Range<Int>, style: RichTextCopy.Style)]

    private static let telegram = PlatformPasteboardType("TelegramTextPboardType")

    func testStyledTextIsOfferedInEveryForm() {
        let board = MemoryPasteboard()
        let copy = RichTextCopy("a b", styles: [(0 ..< 1, .bold)])
        copy.write(to: board, telegram: Data([1, 2]))
        XCTAssertEqual(board.types, [.html, .rtf, .string, Self.telegram])
        XCTAssertEqual(board.string(forType: .html), "<meta charset=\"utf-8\"><span style=\"white-space:pre-wrap\"><b>a</b> b</span>")
        XCTAssertEqual(board.data(forType: .rtf), Data(copy.rtf.utf8))
        XCTAssertEqual(body(copy), "{\\b a}{ b}")
        XCTAssertEqual(board.string(forType: .string), "a b")
        XCTAssertEqual(board.data(forType: Self.telegram), Data([1, 2]))
    }

    func testTextWithoutStylesIsOfferedAsBefore() {
        let unstyled: [Marks] = [[], [(3 ..< 9, .bold)], [(1 ..< 1, .italic)], [(0 ..< 3, .link("javascript:alert(1)"))]]
        for marks in unstyled {
            let board = MemoryPasteboard()
            RichTextCopy("a\0b", styles: marks).write(to: board, telegram: nil)
            XCTAssertEqual(board.types, [.string])
            XCTAssertEqual(board.string(forType: .string), "a\0b")
            XCTAssertNil(board.data(forType: .html))
            XCTAssertNil(board.data(forType: .rtf))
        }
    }

    #if canImport(AppKit)
    func testTheSystemReadsTheSameTextAndStyles() throws {
        var random = SeededGenerator(state: 11)
        for _ in 0 ..< 60 {
            let text = random.text(), marks = random.marks().filter { !$0.style.isBlockForTest }
            let copy = RichTextCopy(text, styles: marks)
            for (data, type) in [(Data(copy.rtf.utf8), NSAttributedString.DocumentType.rtf), (Data(copy.html.utf8), .html)] {
                let read = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil)
                assertSame(read, text: text, marks: marks, "\(type.rawValue): \(text.debugDescription) \(marks)")
            }
        }
    }

    private func assertSame(_ read: NSAttributedString, text: String, marks: Marks, _ label: String) {
        let units = Array(text.utf16)
        guard (read.string as NSString).replacingOccurrences(of: "\u{2028}", with: "\n") == text else { return XCTFail("\(read.string.debugDescription) \(label)") }
        for index in units.indices where units[index] != 0x0A && units[index] != 0x20 && units[index] != 0xDE00 {
            let attributes = read.attributes(at: index, effectiveRange: nil)
            let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            func has(_ style: RichTextCopy.Style) -> Bool { marks.contains { $0.style == style && $0.range.contains(index) } }
            let link = marks.enumerated().filter { $0.element.range.contains(index) && $0.element.style.url != nil }.max { ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset) }
            XCTAssertEqual(traits.contains(.bold), has(.bold), "bold \(index) \(label)")
            XCTAssertEqual(traits.contains(.italic), has(.italic), "italic \(index) \(label)")
            XCTAssertEqual(attributes[.strikethroughStyle] as? Int ?? 0 != 0, has(.strikethrough), "strikethrough \(index) \(label)")
            XCTAssertEqual((attributes[.link] as? URL)?.absoluteString, link?.element.style.url, "link \(index) \(label)")
            if link == nil { XCTAssertEqual(attributes[.underlineStyle] as? Int ?? 0 != 0, has(.underline), "underline \(index) \(label)") }
        }
    }
    #endif

    private func body(_ copy: RichTextCopy) -> String {
        let head = "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}{\\f1\\fmodern Courier New;}}\n"
        XCTAssertTrue(copy.rtf.hasPrefix(head) && copy.rtf.hasSuffix("}"))
        return String(copy.rtf.dropFirst(head.count).dropLast())
    }
}

private extension RichTextCopy.Style {
    var isBlockForTest: Bool { self == .quote || self == .pre }
    var url: String? {
        if case let .link(url) = self { return url }
        return nil
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ state >> 31) &* 0x9E37_79B9_7F4A_7C15
    }

    mutating func text() -> String {
        "a" + (0 ..< Int.random(in: 0 ... 14, using: &self)).map { _ in ["b", "<", "&", "\"", "\\", "{", "}", " x", "\n", "é", "Ж", "ש", "ل", "😀", "7"].randomElement(using: &self)! }.joined() + "z"
    }

    mutating func marks() -> [(range: Range<Int>, style: RichTextCopy.Style)] {
        (0 ..< Int.random(in: 1 ... 7, using: &self)).map { _ in
            let start = Int.random(in: 0 ... 15, using: &self)
            let style: RichTextCopy.Style = [.bold, .italic, .underline, .strikethrough, .code, .quote, .pre, .link("https://a.example/?b=1&c=2"), .link("tg://resolve?domain=b")].randomElement(using: &self)!
            return (start ..< start + Int.random(in: 0 ... 9, using: &self), style)
        }
    }
}
