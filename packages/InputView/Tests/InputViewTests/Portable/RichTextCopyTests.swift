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
            XCTAssertEqual(board.types, [.string, Self.telegram])
            XCTAssertEqual(board.string(forType: .string), "a\0b")
            XCTAssertNil(board.data(forType: .html))
            XCTAssertNil(board.data(forType: .rtf))
        }
    }

    func testEveryStyleHasItsMark() {
        let cases: [(RichTextCopy.Style, String, String)] = [
            (.bold, "<b>x</b>", "{\\b x}"), (.italic, "<i>x</i>", "{\\i x}"), (.underline, "<u>x</u>", "{\\ul x}"),
            (.strikethrough, "<s>x</s>", "{\\strike x}"), (.code, "<code>x</code>", "{\\f1 x}"),
            (.link("https://example.org/?a=1&b=2"), "<a href=\"https://example.org/?a=1&amp;b=2\">x</a>",
             "{\\field{\\*\\fldinst{HYPERLINK \"https://example.org/?a=1&b=2\"}}{\\fldrslt {x}}}"),
        ]
        for (style, html, rtf) in cases {
            let copy = RichTextCopy("x", styles: [(0 ..< 1, style)])
            XCTAssertEqual(flow(copy), html)
            XCTAssertEqual(body(copy), rtf)
        }
        let quote = RichTextCopy("x", styles: [(0 ..< 1, .quote)]), pre = RichTextCopy("x", styles: [(0 ..< 1, .pre)])
        XCTAssertEqual(html(quote), "<blockquote style=\"white-space:pre-wrap\">x</blockquote>")
        XCTAssertEqual(body(quote), "\\pard\\li720 {x}")
        XCTAssertEqual(html(pre), "<pre><code>x</code></pre>")
        XCTAssertEqual(body(pre), "{\\f1 x}")
    }

    func testOverlappingStylesAreSplit() {
        let copy = RichTextCopy("abcdef", styles: [(0 ..< 4, .bold), (2 ..< 6, .italic), (1 ..< 5, .link("tg://a")), (3 ..< 5, .bold)])
        XCTAssertEqual(flow(copy), "<b>a</b><a href=\"tg://a\"><b>b<i>c</i></b><b><i>de</i></b></a><i>f</i>")
        XCTAssertEqual(body(copy), "{\\b a}{\\field{\\*\\fldinst{HYPERLINK \"tg://a\"}}{\\fldrslt {\\b b}{\\b\\i c}{\\b\\i de}}}{\\i f}")
        let links = RichTextCopy("abc", styles: [(0 ..< 3, .link("tg://a")), (1 ..< 2, .link("tg://b"))])
        XCTAssertEqual(flow(links), "<a href=\"tg://a\">a</a><a href=\"tg://b\">b</a><a href=\"tg://a\">c</a>")
    }

    func testBlocksKeepTheEmptyLinesAroundThem() {
        func html(_ text: String, _ marks: Marks) -> String {
            self.html(RichTextCopy(text, styles: marks)).replacingOccurrences(of: " style=\"white-space:pre-wrap\"", with: "")
        }
        XCTAssertEqual(html("a\nq\nb", [(2 ..< 3, .quote)]), "<span>a</span><blockquote>q</blockquote><span>b</span>")
        XCTAssertEqual(html("a\nq\nb", [(2 ..< 4, .quote)]), "<span>a</span><blockquote>q</blockquote><span>b</span>")
        XCTAssertEqual(html("a\n\nq\n\nb", [(3 ..< 4, .quote)]), "<span>a<br><br></span><blockquote>q</blockquote><span><br>b</span>")
        XCTAssertEqual(html("q\nr", [(0 ..< 1, .quote), (2 ..< 3, .quote)]), "<blockquote>q</blockquote><span></span><blockquote>r</blockquote>")
        XCTAssertEqual(html("q\nr", [(0 ..< 1, .quote), (1 ..< 3, .quote)]), "<blockquote>q</blockquote><blockquote>r</blockquote>")
        XCTAssertEqual(html("a\nq", [(1 ..< 3, .quote)]), "<span>a</span><blockquote>q</blockquote>")
        XCTAssertEqual(html("\n  if a\n\tb\n", [(0 ..< 11, .pre)]), "<pre><code>\n  if a\n\tb\n</code></pre>")
        let copy = RichTextCopy("a\nq\nr\nb", styles: [(2 ..< 5, .quote)])
        XCTAssertEqual(body(copy), "{a}\\par\n\\pard\\li720 {q}\\par\n{r}\\par\n\\pard {b}")
    }

    func testTextIsEscaped() {
        let copy = RichTextCopy("<b>&\"\\{}\t\u{A0}é😀\u{5E9}\u{5DC}\u{202E}\r\n\u{2028}\u{0}\u{1B}\u{9F}z", styles: [(0 ..< 99, .bold)])
        XCTAssertEqual(flow(copy), "<b>&lt;b&gt;&amp;&quot;\\{}\t\u{A0}é😀\u{5E9}\u{5DC}\u{202E}<br><br>z</b>")
        XCTAssertEqual(body(copy), "{\\b <b>&\"\\\\\\{\\}\\tab \\u160?\\u233?\\u-10179?\\u-8704?\\u1513?\\u1500?\\u8238?}\\par\n\\par\n{\\b z}")
    }

    func testOnlySafeLinksAreWritten() {
        for url in ["", "example.org", "//example.org", "javascript:alert(1)", " https://a", "java\nscript:a", "data:text/html,a", "file:///etc/passwd", "vbscript:a", "http", ":", "smb://a"] {
            XCTAssertEqual(flow(RichTextCopy("xy", styles: [(0 ..< 2, .link(url)), (0 ..< 1, .bold)])), "<b>x</b>y", url)
        }
        let hostile = RichTextCopy("x", styles: [(0 ..< 1, .link("HTTPS://a/\"><script>{\\field}\n%20é"))])
        let url = "HTTPS://a/%22%3E%3Cscript%3E%7B%5Cfield%7D%0A%20%C3%A9"
        XCTAssertEqual(flow(hostile), "<a href=\"\(url)\">x</a>")
        XCTAssertEqual(body(hostile), "{\\field{\\*\\fldinst{HYPERLINK \"\(url)\"}}{\\fldrslt {x}}}")
    }

    func testOddRangesAreHarmless() {
        let copy = RichTextCopy("a😀b", styles: [(Int.min ..< 2, .bold), (2 ..< Int.max, .italic), (2 ..< 3, .underline), (-5 ..< -1, .code), (4 ..< 4, .quote), (90 ..< 99, .pre)])
        XCTAssertEqual(flow(copy), "<b>a😀</b><i>b</i>")
        XCTAssertEqual(body(copy), "{\\b a\\u-10179?\\u-8704?}{\\i b}")
    }

    func testManyStylesAndLongLinksStaySmall() {
        let count = 20_000, long = "https://a/" + String(repeating: "&", count: 4_096)
        let text = String(repeating: "a\n", count: count)
        var marks: Marks = [(0 ..< 2 * count, .link(long))]
        for index in 0 ..< count {
            marks.append((index ..< 2 * count - index, [.bold, .italic, .underline, .strikethrough, .code][index % 5]))
            marks.append((2 * index ..< 2 * index + 1, .quote))
        }
        let copy = RichTextCopy(text, styles: marks)
        XCTAssertLessThan(copy.html.utf8.count, 12_000_000)
        XCTAssertLessThan(copy.rtf.utf8.count, 6_000_000)
        XCTAssertFalse(html(RichTextCopy("a", styles: [(0 ..< 1, .link("https://" + String(repeating: "a", count: 1 << 20)))])).contains("<a"))
    }

    func testRandomTextIsAlwaysWellFormed() throws {
        var random = SeededGenerator(state: 7)
        for _ in 0 ..< 2_000 {
            let copy = RichTextCopy(random.text(), styles: random.marks())
            XCTAssertTrue(copy.rtf.utf8.allSatisfy { $0 < 0x7F })
            var depth = 0, isEscaped = false
            for unit in copy.rtf.utf8 {
                if isEscaped { isEscaped = false } else if unit == UInt8(ascii: "\\") { isEscaped = true } else if unit == UInt8(ascii: "{") { depth += 1 } else if unit == UInt8(ascii: "}") { depth -= 1 }
                XCTAssertGreaterThanOrEqual(depth, 0)
            }
            XCTAssertEqual(depth, 0)
            var open: [Substring] = []
            for part in html(copy).split(separator: "<").dropFirst(html(copy).hasPrefix("<") ? 0 : 1) where !part.hasPrefix("br>") {
                let name = try XCTUnwrap(part.split(separator: ">").first?.split(separator: " ").first)
                if name.hasPrefix("/") { XCTAssertEqual(open.popLast(), name.dropFirst()) } else { open.append(name) }
            }
            XCTAssertEqual(open, [])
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

    private func html(_ copy: RichTextCopy) -> String {
        XCTAssertTrue(copy.html.hasPrefix("<meta charset=\"utf-8\">"))
        return String(copy.html.dropFirst(22))
    }

    private func flow(_ copy: RichTextCopy) -> String {
        let html = html(copy)
        XCTAssertTrue(html.hasPrefix("<span style=\"white-space:pre-wrap\">") && html.hasSuffix("</span>"), html)
        return String(html.dropFirst(35).dropLast(7))
    }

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
