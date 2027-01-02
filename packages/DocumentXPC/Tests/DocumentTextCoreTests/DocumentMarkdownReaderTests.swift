import DocumentRecords
@testable import DocumentTextCore
import TelegramRust
import XCTest

@available(macOS 12.0, *)
final class DocumentMarkdownReaderTests: XCTestCase {
    private static let documents: [(source: String, runs: [String])] = [
        ("    code\n\n      more\n\ntext\n```swift extra\nlet a = \"<b>\"\n```\n~~~\nopen fence",
         ["code⏎⏎  more⏎ code#1", "text p#2", "let a = \"<b>\"⏎ code(swift extra)#3", "open fence⏎ code#4"]),
        ("| a | b | c |\n|:--|:-:|--:|\n| 1 | *2* | `x\\|y` |\n| only |\n\nafter",
         ["a cell#3/head#2/table[0, 1, 2]#1", "b cell1#4/head#2/table[0, 1, 2]#1", "c cell2#5/head#2/table[0, 1, 2]#1", "1 cell#7/row1#6/table[0, 1, 2]#1", "2 +1 cell1#8/row1#6/table[0, 1, 2]#1", "x|y +4 cell2#9/row1#6/table[0, 1, 2]#1", "only cell#11/row2#10/table[0, 1, 2]#1", "after p#14"]),
        ("[site](https://example.org/a \"Title\") [tag](tg://resolve?domain=test) [no](javascript:alert(1)) [file](file:///etc/passwd)",
         ["site →https://example.org/a «Title» p#1", "  p#1", "tag →tg://resolve?domain=test p#1", "  p#1", "no p#1", "  p#1", "file p#1"]),
        ("[пример](https://пример.рф/путь?q=ё#я) [space](<https://example.org/a b%20c%zz|d>)",
         ["пример →https://xn--e1afmkfd.xn--p1ai/%D0%BF%D1%83%D1%82%D1%8C?q=%D1%91#%D1%8F p#1", "  p#1", "space →https://example.org/a%20b%20c%25zz%7Cd p#1"]),
    ]

    func testDocumentsReadAsOnTheMac() throws {
        for (source, runs) in Self.documents {
            XCTAssertEqual(try described(XCTUnwrap(DocumentMarkdownReader.read(source))), runs, source.debugDescription)
        }
    }

    private func described(_ markdown: DocumentMarkdownText) -> [String] {
        XCTAssertTrue(markdown.isSanitized)
        let names = ["p", "h", "ol", "ul", "li", "code", "quote", "rule", "table", "head", "row", "cell"], text = Array(markdown.text.utf16)
        return markdown.runs.map { run in
            let path = run.components.map { names[$0.kind] + ($0.value > 0 ? "\($0.value)" : "") + ($0.hint.map { "(\($0))" } ?? "") + ($0.columns.isEmpty ? "" : "\($0.columns)") + "#\($0.identity)" }
            let part = String(decoding: text[run.location ..< run.location + run.length], as: UTF16.self).replacingOccurrences(of: "\n", with: "⏎")
            return [part, run.inline > 0 ? "+\(run.inline)" : nil, run.link.map { "→" + $0 }, run.alternate.map { "«\($0)»" }, path.joined(separator: "/")].compactMap { $0 }.joined(separator: " ")
        }
    }

    func testDocumentsBeyondTheLimitsAreRefused() {
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: "a", count: DocumentTextPolicy.maximumTextUnits + 1)))
        XCTAssertNil(DocumentMarkdownReader.read(""))
        let definition = "[a]: https://example.org/" + String(repeating: "u", count: 1_000) + "\n\n"
        let links = DocumentMarkdownReader.read(definition + String(repeating: "[a] ", count: 1_000))?.runs.compactMap(\.link).count
        XCTAssertEqual(links, 98)
    }

    func testSimpleASCIIWebLinkMatchesURLAndSafeLinkOnGeneratedInputs() {
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        func referenceSafeLink(_ value: String) -> String? {
            guard !value.isEmpty, value.utf8.count <= 8192,
                  !value.unicodeScalars.contains(where: separators.contains),
                  let url = URL(string: value), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "tg"].contains(scheme) else { return nil }
            if scheme != "tg", url.host?.isEmpty != false { return nil }
            return value
        }

        let schemes = ["https://", "http://", "tg://", "HTTPS://", "ftp://", "mailto:", "javascript:", "file://", " ", ""]
        let hosts = ["example.org", "www.telegram.org", "a-b.c1.io", "xn--e1afmkfd.xn--p1ai", "EXAMPLE.ORG", "127.0.0.1", "a..b", "-a.org", "a-.org", ".a.org", "a.org.", "example.org:8080", "user@example.org", "пример.рф", ""]
        let tails = ["", "/", "/p/42", "/a?x=1&y=2#top", "/a%20b", "/a%zz", "/a%2", "/#a#b", "/a b", "/a\nb", "/a\u{200e}b", "/a/(b)", "/a/b_c~1!$&'()*+,;=:@", "/<script>", "/привет"]

        var fastHits = 0
        var state: UInt64 = 0x7a9b_1122_3344_5566
        func pick(_ items: [String]) -> String {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return items[Int((state >> 33) % UInt64(items.count))]
        }

        var candidates: [String] = []
        for s in ["https://", "http://", "tg://"] {
            for h in ["example.org", "a-b.org", "a..b", "-a.org", "a-.org", "127.0.0.1", ""] {
                for t in ["", "/p/1?a=1#x", "/#a#b", "/a%20b", "/a%zz", "/a b"] {
                    candidates.append(s + h + t)
                }
            }
        }
        for _ in 0 ..< 500 {
            candidates.append(pick(schemes) + pick(hosts) + pick(tails))
        }

        var none: [UInt8] = []
        for candidate in candidates {
            XCTAssertEqual(DocumentTextPolicy.safeLink(candidate), referenceSafeLink(candidate), candidate.debugDescription)
            if telegram_document_records_plain_link(0, candidate, candidate.utf8.count, &none, 0) == TELEGRAM_RUST_DONE {
                fastHits += 1
                XCTAssertEqual(URL(string: candidate)?.absoluteString, candidate, candidate.debugDescription)
                XCTAssertEqual(referenceSafeLink(candidate), candidate, candidate.debugDescription)
            }
        }
        XCTAssertGreaterThan(fastHits, 25)
    }
}
