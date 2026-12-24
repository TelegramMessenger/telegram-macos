@testable import CodeHighlightCore
import CodeHighlightTokenizerCore
import Foundation
import XCTest

final class HighlightLanguagesTests: XCTestCase {
    private static let tokenizer: CodeHighlightTokenizer? = {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return (try? Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))).flatMap(CodeHighlightTokenizer.init)
    }()

    private static let snippets: [(language: String, code: String, spans: String)] = [
        ("swift", "/* a /* b */ */ @objc func run<T>(_ x: Int = 0x1F) -> String? { \"a \\(x + 1) b\" } // end",
         "0 15 1 16 5 23 22 4 25 27 3 28 30 1 20 31 1 27 32 1 20 33 1 6 34 1 25 37 1 6 39 3 27 43 1 20 45 4 10 49 1 6 51 2 20 54 6 27 60 1 20 62 1 6 64 3 16 67 2 6 71 1 20 73 1 10 74 1 6 75 3 16 79 1 6 81 6 1"),
        ("javascript", "const f = async (a, b = /x+\\/[/]/gi) => `n ${a ? `in ${b}` : 1} \\` t`; class A extends B {}",
         "0 5 25 8 1 20 10 5 25 16 1 6 18 1 6 22 1 20 24 2 29 26 1 10 27 2 29 29 1 6 30 1 29 31 1 6 32 3 29 35 1 6 37 2 20 40 3 16 43 2 6 47 1 20 49 4 16 53 2 6 56 1 6 57 1 16 59 1 20 61 1 10 62 1 6 63 6 16 69 1 6 71 5 25 77 1 27 79 7 25 87 1 27 89 2 6"),
        ("typescript", "interface P<T> { readonly id: number; f?: (x: T) => void } type U = 'a' | \"b\";",
         "0 9 25 10 1 11 11 1 20 12 1 11 13 1 20 15 1 6 17 8 25 28 1 20 30 6 18 36 1 6 39 2 20 42 1 6 44 1 20 46 1 11 47 1 6 49 2 20 52 4 25 57 1 6 59 4 25 64 1 11 66 1 20 68 3 16 72 1 20 74 3 16 77 1 6"),
        ("python", "@deco\ndef f(x: int = 3) -> str:\n    return f\"{x!r:>{w}} \" + '''doc\n'''  # c\n",
         "6 3 25 10 1 28 11 1 6 13 1 6 15 3 18 19 1 20 21 1 10 22 1 6 24 2 20 27 3 18 30 1 6 36 6 25 43 2 16 45 1 6 49 1 6 50 1 20 51 1 6 53 2 6 55 2 16 58 1 20 60 10 16 72 3 1"),
        ("markup", "<!DOCTYPE html>\n<a href=\"x&amp;y\" onclick='go(1)'>t</a><style>a{color:red}</style><script>let a=1</script><!-- c -->",
         "0 15 4 16 1 6 17 2 8 19 4 15 23 2 6 25 1 24 26 5 21 31 1 24 32 1 6 33 1 8 34 7 15 41 2 6 43 2 28 45 1 6 46 1 10 47 3 6 51 2 6 53 1 8 54 2 6 56 5 8 61 1 6 62 1 14 63 1 6 64 5 7 69 1 6 73 3 6 76 5 8 81 2 6 83 6 8 89 1 6 90 3 25 95 1 20 96 1 10 97 2 6 99 6 8 105 1 6 106 10 1"),
        ("php", "<p><?php echo \"$a[0] {$b->c}\"; # x\nfunction g(?int $x): void {} ?></p>",
         "0 1 20 2 3 20 9 4 25 14 1 16 15 2 31 17 1 6 18 1 10 19 1 6 20 1 16 21 1 6 22 2 31 24 2 20 26 1 7 27 1 6 28 1 16 29 1 6 31 3 1 35 8 25 44 1 28 45 1 6 46 1 20 47 3 25 51 2 31 53 2 6 56 4 25 61 2 6 64 4 20 69 1 20"),
        ("css", "@media (min-width: 10px) { a:hover::before { content: \"\\\"\"; margin: -1.5em !important } }",
         "0 7 23 7 1 6 8 9 7 17 1 6 18 1 23 19 2 10 21 2 23 23 1 6 25 1 6 27 15 14 43 1 6 45 7 7 52 1 6 54 4 16 58 1 6 60 6 7 66 1 6 68 4 10 75 10 30 86 1 6 88 1 6"),
        ("bash", "if [ \"$A\" = '1' ]; then cat <<'EOF'\n$x\nEOF\nfi; for i in ${b[@]}; do echo `ls $i` $((1+2)); done",
         "0 2 25 3 1 6 5 1 16 6 2 31 8 1 16 10 1 20 12 3 16 16 2 6 19 4 25 24 3 28 28 2 20 30 12 16 43 2 25 45 1 6 47 3 25 51 1 31 53 2 25 56 3 31 59 1 6 60 1 31 61 1 6 62 1 31 63 1 6 65 2 25 68 4 27 73 1 31 74 2 28 76 4 31 81 3 31 84 1 10 85 1 20 86 1 10 87 2 31 89 1 6 91 4 25"),
        ("sql", "SELECT `a`, COUNT(*) FROM \"t\" WHERE x <> 'it''s' AND y >= 1.5e3 -- c\nLIMIT 10;",
         "0 6 25 7 1 6 9 2 6 12 5 28 17 1 6 18 1 20 19 1 6 21 4 25 26 3 16 30 5 25 38 2 20 41 7 16 49 3 20 55 2 20 58 3 10 64 4 1 69 5 25 75 2 10 77 1 6"),
        ("cpp", "#include <map>\ntemplate <class T> auto f(T&& x) -> decltype(x) { return R\"q(a\")q\"; } // 1'000",
         "0 1 7 1 7 25 8 1 7 9 5 16 15 8 25 24 1 20 25 5 25 31 1 27 32 1 20 34 4 25 39 1 28 40 1 6 42 2 20 46 1 6 48 2 20 51 8 25 59 1 6 61 1 6 63 1 6 65 6 25 72 9 16 81 1 6 83 1 6 85 8 1"),
        ("ruby", "class A < B; def m(x) = \"#{x} \\n\" + %w[a b] + <<~E\n  h #{1}\nE\nend # c",
         "0 5 25 6 1 27 8 1 20 10 1 11 11 1 6 13 3 25 17 1 28 18 1 6 20 1 6 22 1 20 24 1 16 25 2 6 28 1 6 29 4 16 34 1 20 36 7 16 44 1 20 46 3 6 49 1 12 50 5 16 55 2 6 57 1 10 58 1 6 59 1 16 60 1 12 62 3 25 66 3 1"),
        ("markdown", "# T\n**b _i_** `c` [l](u \"t\")\n```swift\nlet a = 1\n```\n- x\n",
         "0 1 6 1 2 30 4 2 6 8 1 6 10 3 6 18 6 22 24 3 16 27 1 22 29 3 6 48 3 6 52 1 6"),
        ("json", "{\"a\": [1, -2.5e+3, true, null], \"b\\\"c\": \"d\"}",
         "0 1 6 1 3 7 4 1 20 6 1 6 7 1 10 8 1 6 10 7 10 17 1 6 19 4 9 23 1 6 25 4 25 29 2 6 32 6 7 38 1 20 40 3 16 43 1 6"),
        ("yaml", "a: &x !!str 'b' # c\n- *x\n- |\n  text\n",
         "0 1 23 1 1 6 3 2 30 6 5 8 12 3 16 16 3 1 20 1 6 22 2 30 25 1 6 27 1 6 28 7 16"),
        ("diff-typescript", "@@ -1 +1 @@\n let s = `a\n-b ${1}\n+b ${2}\n c`;\n",
         "13 3 25 19 1 20 24 8 13 32 8 19 43 1 6"),
        ("diff", "--- a/x.py\n+++ b/x.py\n@@ -1 +1 @@\n-print('a')\n+print(\"b\")\n",
         "0 10 13 11 10 19 34 12 13 46 12 19"),
        ("csharp", "var s = $@\"a {x:N2} \"\"b\"\"\"; [Attr] public record P<T>(int A) where T : new();",
         "0 3 25 6 1 20 8 5 16 13 1 6 15 1 6 18 1 6 19 7 16 26 1 6 28 1 6 29 4 27 33 1 6 35 6 25 42 6 25 49 1 28 50 1 6 51 1 27 52 2 6 54 3 25 59 1 6 61 5 25 67 1 27 69 1 6 71 3 25 74 3 6"),
        ("latex", "\\begin{equation} a^2 % c\n\\end{equation} $x_1$ \\textbf{b}",
         "0 6 14 6 1 6 7 8 25 15 1 6 21 3 1 25 4 14 29 1 6 30 8 25 38 1 6 40 5 16 46 7 14 53 1 6 55 1 6")
    ]

    private func spans(_ language: String, _ code: String) throws -> [CodeHighlightSpan]? {
        try XCTUnwrap(Self.tokenizer).tokenize(language: language, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) }
    }

    func testSnippetsKeepTheSpansOfTheEarlierTokenizer() throws {
        for (language, code, expected) in Self.snippets {
            let found = try XCTUnwrap(spans(language, code), language)
            XCTAssertEqual(found.map { "\($0.range.location) \($0.range.length) \($0.kind.rawValue)" }.joined(separator: " "), expected, language)
        }
    }

    func testEveryLanguageReadsEverySnippet() throws {
        XCTAssertGreaterThan(CodeHighlightLanguages.supported.count, 400)
        for name in CodeHighlightLanguages.supported {
            for (_, code, _) in Self.snippets { XCTAssertNotNil(try spans(name, code), name) }
        }
    }

    func testCommonLabelsUseTheirGrammar() throws {
        for (label, grammar, code) in [
            ("golang", "go", "func main() { return 1 }"), ("Objective-C", "objectivec", "@interface A : NSObject @end"), ("python3", "python", "def f(): return 1"),
            ("jsonc", "json", "{\"a\": 1} // b"), ("PostgreSQL", "sql", "SELECT 1 FROM t"), ("console", "shell-session", "$ ls -la\nfile"),
            ("terraform", "hcl", "resource \"a\" \"b\" { c = 1 }"), ("asm", "nasm", "mov eax, 1 ; b"), ("pwsh", "powershell", "Get-Item $a"), ("patch", "diff", "-a\n+b\n")
        ] {
            XCTAssertEqual(CodeHighlightLimits.normalizedLanguage(label), grammar)
            let expected = try XCTUnwrap(spans(grammar, code), grammar)
            XCTAssertFalse(expected.isEmpty, grammar)
            XCTAssertEqual(try spans(label, code), expected, label)
        }
        XCTAssertEqual(CodeHighlightLimits.normalizedLanguage("diff-golang"), "diff-go")
        for label in ["golan", "go lang", "python4", "text", "plaintext"] { XCTAssertNil(CodeHighlightLimits.normalizedLanguage(label), label) }
    }

    func testEveryLabelLeadsToASupportedGrammar() {
        for (label, grammar) in CodeHighlightLanguages.grammarsByLabel {
            XCTAssertTrue(CodeHighlightLanguages.supported.contains(grammar), grammar)
            XCTAssertFalse(CodeHighlightLanguages.supported.contains(label), label)
        }
    }

    func testLongListsAreHighlighted() throws {
        let code = (0 ..< 1_400).map { "    \"src/*/file\($0)/*.swift\",\n" }.joined()
        for language in ["javascript", "python", "go", "bash"] {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(spans(language, code), language).count, 1_400, language)
        }
    }

    func testDeepAndLongCodeEndsOnASmallStack() throws {
        let nested = String(repeating: "`${", count: 200) + "1" + String(repeating: "}`", count: 200)
        let codes = [
            ("javascript", nested), ("javascript", String(repeating: "(", count: 60_000)), ("markup", String(repeating: "<a b='c'>", count: 6_000)), ("markdown", String(repeating: "[*_`", count: 12_000)),
            ("bash", String(repeating: "\"$(", count: 9_000)), ("swift", String(repeating: "\"\\(", count: 9_000)), ("json", String(repeating: "[{\"a\":1},", count: 6_500)), ("css", String(repeating: "a{b:url(", count: 8_000))
        ]
        let tokenizer = try XCTUnwrap(Self.tokenizer), done = expectation(description: "done")
        let thread = Thread {
            for (language, code) in codes {
                let first = tokenizer.tokenize(language: language, code: code)
                XCTAssertEqual(first, tokenizer.tokenize(language: language, code: code), language)
                if let first { XCTAssertNotNil(CodeHighlightLimits.decode(first, code: code), language) }
            }
            done.fulfill()
        }
        thread.stackSize = 512 << 10
        thread.start()
        wait(for: [done], timeout: 300)
    }
}
