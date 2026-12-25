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
            ("/(?:ab|abc|a|abcd|b)e/,,", "abcde abce abe ae ce", ["abcde", "abce", "abe", "ae"]), ("/\\b(?:in|int|if|import|interface|for)\\b/,,", "int inte interface in import imports", ["int", "interface", "in", "import"]),
            ("/(?:a|ab|abc|abd|b|)c/,,", "abdc c", ["abdc", "c"]), ("/(?:x|^|yy|zz|q)a/,,", "a xa yya za", ["a", "xa", "yya"]), ("/(?:[ab]|ac|$|d|e)x?/,,", "acdx", ["a", "dx"]), ("/(?!b)[a-c]+/,,", "bbacb", ["acb"]),
            ("/(?!ab)[a-c]/,,", "abcaab", ["b", "c", "a", "b"]), ("/(?=[bc])(?:ab|c|b.)/,,", "abcab!", ["bc", "b!"]), ("/a(?!b)/,,", "ab a", ["a"]), ("/a(?=b)/,,", "a ab", ["a"]), ("/(?=(a)|b)\\1c?/,,", "ac", ["ac"]),
            ("/(?:(?!\\})[^{])+/,,", "a{b}c", ["a", "b", "c"]), ("/^b|\\bc/,,", "ab b c", ["c"]), ("/z{3}/,,", "zz zzz", ["zzz"]), ("/(?:ab){2,}$/,,", "abab ababab", ["ababab"])
        ]
        for (pattern, code, expected) in cases { XCTAssertEqual(found(pattern, code)?.joined(), expected.joined(), pattern) }
    }

    private indirect enum Node {
        case byte(Character), set(String), sequence([Node]), choice([Node]), loop(Node, Int, Int, isLazy: Bool), look(Node, isNegative: Bool), start, end, edge

        var source: String {
            switch self {
            case let .byte(byte): return String(byte)
            case let .set(bytes): return "[" + bytes + "]"
            case let .sequence(items): return items.map(\.source).joined()
            case let .choice(items): return "(?:" + items.map(\.source).joined(separator: "|") + ")"
            case let .loop(body, least, most, isLazy): return "(?:" + body.source + "){\(least),\(most)}" + (isLazy ? "?" : "")
            case let .look(body, isNegative): return (isNegative ? "(?!" : "(?=") + body.source + ")"
            case .start: return "^"
            case .end: return "$"
            case .edge: return "\\b"
            }
        }

        func match(_ code: [Character], _ position: Int, _ next: @escaping (Int) -> Int?) -> Int? {
            func isWord(_ index: Int) -> Bool { code.indices.contains(index) && code[index] != " " }
            switch self {
            case let .byte(byte): return position < code.count && code[position] == byte ? next(position + 1) : nil
            case let .set(bytes): return position < code.count && bytes.contains(code[position]) ? next(position + 1) : nil
            case let .sequence(items):
                guard let first = items.first else { return next(position) }
                return first.match(code, position) { Node.sequence(Array(items.dropFirst())).match(code, $0, next) }
            case let .choice(items): return items.lazy.compactMap { $0.match(code, position, next) }.first
            case let .loop(body, least, most, isLazy):
                let leave = { least > 0 ? nil : next(position) }, repeated = Node.loop(body, max(0, least - 1), most - 1, isLazy: isLazy)
                let repeats = { most == 0 ? nil : body.match(code, position) { repeated.match(code, $0, next) } }
                return isLazy ? leave() ?? repeats() : repeats() ?? leave()
            case let .look(body, isNegative): return (body.match(code, position) { $0 } == nil) == isNegative ? next(position) : nil
            case .start: return position == 0 ? next(position) : nil
            case .end: return position == code.count ? next(position) : nil
            case .edge: return isWord(position - 1) != isWord(position) ? next(position) : nil
            }
        }
    }

    func testRandomPatternsAgreeWithAPlainMatcher() {
        var state: UInt64 = 7
        func random(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        func word() -> Node { .sequence((0 ... random(3)).map { _ in .byte(["a", "b", "c"][random(3)]) }) }
        func solid(_ depth: Int) -> Node {
            switch random(depth == 0 ? 3 : 5) {
            case 0: return .set(["ab", "bc", "a ", "abc"][random(4)])
            case 1, 2: return word()
            case 3: return .choice((0 ... random(8)).map { _ in solid(depth - 1) })
            default: return .sequence([node(depth - 1), solid(depth - 1)])
            }
        }
        func node(_ depth: Int) -> Node {
            switch random(depth == 0 ? 5 : 11) {
            case 0, 1: return solid(0)
            case 2: return [Node.start, .end, .edge, .edge][random(4)]
            case 3, 4: return solid(depth)
            case 5, 6: return .sequence((0 ... random(4)).map { _ in node(depth - 1) })
            case 7: return .choice((0 ... random(6)).map { _ in node(depth - 1) })
            case 8, 9:
                let least = random(3)
                return .loop(solid(depth - 1), least, least + random(4), isLazy: random(2) == 0)
            default: return .look(node(depth - 1), isNegative: random(2) == 0)
            }
        }
        for _ in 0 ..< 3_000 {
            let node = node(3), tokenizer = CodeHighlightTokenizer(grammarData: grammar(["/" + node.source + "/y,,"], [[Token("keyword", 0)]]))
            for _ in 0 ..< 4 {
                let code = (0 ... random(12)).map { _ in Character(["a", "b", "c", " ", "a", "b"][random(6)]) }
                let first = code.indices.lazy.compactMap { start in node.match(code, start) { $0 }.map { start ..< $0 } }.first
                let spans = tokenizer?.tokenize(language: "javascript", code: String(code)).flatMap { CodeHighlightLimits.decode($0, code: String(code)) }
                XCTAssertNotNil(spans, node.source)
                if let first, !first.isEmpty { XCTAssertEqual(spans?.first?.range.location, first.lowerBound, node.source + " in " + String(code)) }
                if first == nil { XCTAssertEqual(spans?.count, 0, node.source + " in " + String(code)) }
            }
        }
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

    func testALanguageWithoutAGrammarHasNoSpans() {
        let tokenizer = CodeHighlightTokenizer(grammarData: grammar(["/a/,,"], [[Token("keyword", 0)]]))
        XCTAssertEqual(tokenizer?.tokenize(language: "python", code: "a"), Data())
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
        for pattern in ["/(?:a|aa)+$/,,", "/(?:a*)*[^a]{2}/,,", "/(a+)+$/,,", "/(?=(?:a|b|ab)+$)a/,,"] { XCTAssertNil(found(pattern, code), pattern) }
        XCTAssertEqual(found("/(?:a*)*b/,,", code), [])
        XCTAssertEqual(found("/[^!]+!/,,", code)?.first?.utf8.count, code.utf8.count)
        XCTAssertEqual(found("/(?:\\\\.|[^\\\\!])*!/,,", code)?.first?.utf8.count, code.utf8.count)
    }
}
