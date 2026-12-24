import CodeHighlightCore
import CodeHighlightTokenizerCore
import Foundation
import XCTest

final class HighlightPatternTests: XCTestCase {
    private struct Token {
        let name: String
        let patterns: [Int]

        init(_ name: String, _ patterns: Int...) { (self.name, self.patterns) = (name, patterns) }
    }

    private func grammar(_ patterns: [String], _ grammars: [[Token]]) -> Data {
        var data = Data()
        func byte(_ value: Int) { data.append(UInt8(value)) }
        func word(_ value: Int) { [value & 255, value >> 8].forEach(byte) }
        func text(_ value: String) {
            let count = value.utf8.count
            (count < 254 ? [count] : [255, count & 255, count >> 8 & 255, count >> 16]).forEach(byte)
            data.append(contentsOf: value.utf8)
        }
        word(patterns.count)
        patterns.forEach(text)
        word(grammars.count)
        for tokens in grammars {
            byte(tokens.count)
            for token in tokens {
                text(token.name)
                byte(token.patterns.count)
                token.patterns.forEach(word)
            }
        }
        word(2)
        for (index, language) in ["javascript", "swift"].enumerated() {
            text(language)
            text(language)
            word(min(index, grammars.count - 1))
        }
        return data
    }

    private func spans(_ patterns: [String], _ grammars: [[Token]], _ code: String, language: String = "javascript") -> [CodeHighlightSpan]? {
        CodeHighlightTokenizer(grammarData: grammar(patterns, grammars))?.tokenize(language: language, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) }
    }

    private func found(_ pattern: String, _ code: String) -> [String]? {
        spans([pattern], [[Token("keyword", 0)]], code)?.map { (code as NSString).substring(with: $0.range) }
    }

    func testPatternsFindWhatTheyDescribe() {
        let cases: [(pattern: String, code: String, found: [String])] = [
            ("/a|ab/,,", "ab b", ["a"]), ("/(?:a|ab)(?:c|bcd)/,,", "abcd", ["abcd"]), ("/a{2,3}/,,", "aaaaaaa a", ["aaaaaa"]), ("/a{2}b{0,1}/,,", "aab aa", ["aab", "aa"]),
            ("/a{,2}/,,", "aa a{,2}", ["a{,2}"]), ("/<.+?>/,,", "<a><b>", ["<a><b>"]), ("/<.+>/,,", "x<a> <b>x", ["<a> <b>"]), ("/x*?y/,,", "zxxy", ["xxy"]), ("/a*+b/,,", "aaab", ["aaab"]),
            ("/a*+a/,,", "aaa", []), ("/(['\"])(?:\\\\.|(?!\\1)[^\\\\])*\\1/,,", "'a\"\\'b' \"c", ["'a\"\\'b'"]), ("/(a)|b\\1/,,", "ba b", ["a"]), ("/(?:(a)|b)*\\1c/,,", "abac", ["abac"]),
            ("/\\w+(?=\\()/,,", "f(g)h(", ["f", "h"]), ("/\\b\\w+(?!\\w|:)/,,", "ab: cd", ["cd"]), ("/(?=(a+))\\1b/,,", "aab", ["aab"]), ("/(?!(a)b)./,,", "ab", ["b"]),
            ("/^a/,,", "a\na", ["a"]), ("/^a/m,,", "a\na", ["a", "a"]), ("/a$/,,", "a\na", ["a"]), ("/a$/m,,", "a\r\na", ["a", "a"]), ("/a.b/,,", "a\nba\rba\u{c}ba b", ["a b"]),
            ("/\\bfoo\\b/,,", "foo_ foo(food", ["foo"]), ("/\\Boo\\b/,,", "foo oo", ["oo"]), ("/[a-c]+/i,,", "aBCd", ["aBC"]), ("/[^a-c]+/i,,", "aBxC", ["x"]), ("/STRASSE/i,,", "Strasse", ["Strasse"]),
            ("/(x)\\1/i,,", "xX", ["xX"]), ("/[\\]\\-^]+/,,", "a]-^b", ["]-^"]), ("/[]a]+/,,", "]a", ["]a"]), ("/[^]]+/,,", "a]", ["a"]), ("/[+-]/,,", "a-b", ["-"]), ("/[\\w.-]+/,,", "a.b-c d", ["a.b-c", "d"]),
            ("/\\x41\\t\\S/,,", "A\tb", ["A\tb"]), ("/[\\x80-\\xFF]+/,,", "aéя", ["éя"]), ("/\\u00e9+/,,", "eéé", ["éé"]), ("/[\\u2190\\u2191x]/,,", "a↑x←", ["↑x←"]), ("/[^\\u2190a]+/,,", "aéb", ["éb"]),
            ("/\\ud83d\\ude00/,,", "a😀", ["😀"]), ("/[\\ud800-\\udbff][\\udc00-\\udfff]/,,", "a😀b", ["😀"]), ("/[\\uD800-\\uDFFF]{2}/,,", "é😀", ["😀"]),
            ("/(?:a*)*b/,,", "aab", ["aab"]), ("/(?:a?){3}b/,,", "ab", ["ab"]), ("/(?:a|b*?)+c/,,", "abac", ["abac"]), ("/(?:ab?)*?c/,,", "aabc", ["aabc"]), ("/(?:x{2}|y)+/,,", "xxyxz", ["xxy"]),
            ("/\\{\\}/,,", "{}", ["{}"]), ("/a{x}/,,", "a{x}", ["a{x}"]), ("/(^|=)b/l,,", "b=b", ["b", "b"]), ("/(\\s)b/l,,", "ab b", ["b"]), ("/(?:c|(a))b/l,,", "cbab", ["cb", "b"]),
            ("/(^|[^x])#.*/l,,", "x# a\n# b", ["# b"]), ("/(^|[^x])#.*/l,,", "#a", ["#a"]), ("/(^|[^#])##/l,,", "### a##", ["##", "##"]), ("/a?b/,,", "xxab b", ["ab", "b"]), ("/[ab]?c/m,,", "abcdc", ["bc", "c"]),
            ("/(^|[^x])(?:#|)/,,", "ab", []), ("/(?:^|a)(?=b)./,,", "bab", ["b", "ab"]), ("/.$/,,", "ab", ["b"]), ("/(?:a|b)?\\b!/,,", "c! b!", ["!", "b!"]),
            ("/(?:if|in|int|is|do)\\b/,,", "int in i do if", ["int", "in", "do", "if"]), ("/(?:a|b|c||d)x/,,", "dx x cx", ["dx", "x", "cx"]), ("/x(?:a|b|c|\\w)$/,,", "xaxd", ["xd"]), ("/x(?:a|b|c|$)/,,", "xdx", ["x"]),
            ("/(?:ab|a|c|d)(?:c|bd)/,,", "abd abc", ["abd", "abc"])
        ]
        for (pattern, code, expected) in cases { XCTAssertEqual(found(pattern, code)?.joined(), expected.joined(), pattern) }
    }

    func testBrokenPatternsAndGrammarsAreRefused() {
        for pattern in ["/[/,,", "/a(/,,", "/a)/,,", "/*a/,,", "/a|+/,,", "/^*/,,", "/a{3,2}/,,", "/[b-a]/,,", "/[\\w-.]/,,", "/\\2(a)/,,", "/\\/,,", "/\\xg0/,,", "/(?<a>b)/,,", "/a/,,0"] {
            XCTAssertNil(found(pattern, "ab"), pattern)
        }
        XCTAssertNil(found("/" + String(repeating: "(", count: 300) + "a" + String(repeating: ")", count: 300) + "/,,", "a"))
        XCTAssertNil(CodeHighlightTokenizer(grammarData: Data()))
        let whole = grammar(["/a/,,", "/b/,x,0"], [[Token("keyword", 0, 1)]])
        XCTAssertNotNil(CodeHighlightTokenizer(grammarData: whole))
        for count in 0 ..< whole.count { XCTAssertNil(CodeHighlightTokenizer(grammarData: whole.prefix(count)), "\(count)") }
        XCTAssertNil(CodeHighlightTokenizer(grammarData: grammar(["/a/,,"], [[Token("keyword", 1)]])))
        XCTAssertNil(CodeHighlightTokenizer(grammarData: grammar(["/a/,,7"], [[Token("keyword", 0)]])))
    }

    func testTokensNestAndGreedyOnesReplaceEarlierOnes() {
        func kinds(_ patterns: [String], _ grammars: [[Token]], _ code: String) -> [String]? {
            spans(patterns, grammars, code)?.map { (code as NSString).substring(with: $0.range) + ":" + $0.kind.themeKey }
        }
        XCTAssertEqual(kinds(["/\"[^\"]*\"/,,", "/#.*/y,,"], [[Token("string", 0), Token("comment", 1)]], "\"a\" # \"b\" c"), ["\"a\":string", "# \"b\" c:comment"])
        XCTAssertEqual(kinds(["/\"[^\"]*\"/,,", "/#.*/,,"], [[Token("string", 0), Token("comment", 1)]], "# \"b\" c"), ["# :comment", "\"b\":string"])
        XCTAssertEqual(kinds(["/\"[^\"]*\"/,,1", "/\\d+/,,"], [[Token("string", 0)], [Token("number", 1)]], "\"a1b\" 2"), ["\"a:string", "1:number", "b\":string"])
        XCTAssertEqual(kinds(["/a/,number,", "/b/,unknown,"], [[Token("keyword", 0), Token("string", 1)]], "ab"), ["a:number", "b:string"])
        XCTAssertEqual(kinds(["/<[^>]*>/,,", "/\\S+/,,"], [[Token("embedded-language", 0), Token("embedded-language-name", 1)], [Token("keyword", 1)]], "swift <let x>"), ["<let:keyword", "x>:keyword"])
    }

    func testTheSameWorkIsRefusedOnEveryMachine() {
        let code = String(repeating: "a", count: CodeHighlightLimits.maximumCodeBytes - 1) + "!"
        for pattern in ["/(?:a|aa)+$/,,", "/(?:a*)*b/,,", "/(a+)+$/,,", "/(?=(?:a|b|ab)+$)a/,,"] { XCTAssertNil(found(pattern, code), pattern) }
        XCTAssertEqual(found("/[^!]+!/,,", code)?.first?.utf8.count, code.utf8.count)
        XCTAssertEqual(found("/(?:\\\\.|[^\\\\!])*!/,,", code)?.first?.utf8.count, code.utf8.count)
    }
}
