import XCTest
import Foundation
import DocumentXPC
import Postbox
import TelegramCore
@testable import LocalAgent

private struct MarkdownRandom {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        return Int(next() % UInt64(bound))
    }

    mutating func pick(_ items: [String]) -> String {
        return items[below(items.count)]
    }
}

private enum MarkdownCorpus {
    static let existing: [String] = [
        "__soft__ ~~old~~ ||secret|| snake_case_name\n> quoted line\nnot a > quote",
        "Use **bold**, `code` and [docs](https://example.com).",
        "[Roman](tg://user?id=42) and [chat](tg://user?id=-5) said hi",
        "Run:\n```bash\necho hi\n```\nDone",
        "## Summary\nAll good",
        "See https://telegram.org and 2 ** 3",
        "Live at `https://app1.tgcloud.ai/` via `npx tgcloud push`",
        "👋 **hi**",
        "\\(\\displaystyle e^{i\\pi} + 1 = 0\\)",
        "Euler: $e^{i\\pi}+1=0$",
        "where $\\alpha$ is small",
        "\\[\nx^2\n\\]",
        "$$a^2$$",
        "costs $5 and $10",
        "`$x^2$` in code",
        "echo $PATH_X and $HOME",
        "plain (x)",
        "```\n\\(x\\)\n```"
    ]

    static let edges: [String] = [
        "", " ", "\n", "\n\n", "\r\n", "\t", "`", "``", "```", "````", "``````", "```\n```", "```\n\n```", "``` ```",
        "*", "**", "****", "**a", "a**", "** a **", "text `", "text *", "text **", "text _", "__", "____", "~~", "||", "|| ||",
        "#", "# ", "#\n", "#x", "# x", "####### x", "\t# x", " # x", "x # y", "# **x** `y`", "#\n# a\n## b",
        ">", "> ", "> a", ">a", "> > a", "> `a` **b**", "x\n> y\n> z\nw",
        "a\r\n# b\r\n> c\r\n```\r\nd\r\n```\r\n", "a\tb\t**c**\t`d`",
        "[", "]", "[]", "[]()", "[a]", "[a](", "[a](b)", "[a]()", "[](https://x.y)", "[a](https://x.y/(z))", "[a](https://x.y/(z)) tail)",
        "[a [b](https://x.y)](https://z.w)", "[a\n](https://x.y)", "[a](https://x.y\n)", "[[[[a](ftp://x)", "[**a**](https://x.y)",
        "**[a](https://x.y)**", "`[a](https://x.y)`", "**a `b** c`", "`a **b` c**", "**a\nb**", "__a\nb__", "`a\nb`", "**__a__**", "__**a**__",
        "~~||a||~~", "****a****", "**a****b**", "`a``b`", "`` a ` b ``", "snake_case __x__ _y_ *z*",
        "👋", "👋 **👋** `👋` [👋](https://x.y/👋)", "👨‍👩‍👧‍👦 **family** 🇦🇪", "e\u{301} **e\u{301}** `e\u{301}`", "日本語 **太字** `コード`",
        "🙂```🙂\n🙂\n```🙂", "# 👋 title\n> 👋 quote",
        "https://telegram.org", "www.example.com", "mail@example.com", "see https://a.b/c_(d) and http://x.y.", "**https://a.b**",
        "`https://a.b`", "`http://a b`", "`https://`", "`https://a`", "[x](https://a.b) https://c.d", "https://a.b/**c**",
        "```swift", "```swift\n", "```swift\ncode", "```swift\ncode\n", "```swift\ncode\n\n\n", "```swift\ncode\n`", "```swift\ncode\n``",
        "```two words\ncode", "```two words\ncode\n```", "```\n", "```\ncode", "x\n```", "x\n```\n", "x ``` y", "x ``` y ``` z",
        "x ```\ncode", "  ```\n  code", "\t```py\n\tcode", "- ```\ncode", "> ```\ncode", "# ```\ncode", "```a```b```c", "```a```\n```b",
        "```a\n```\n```\nb", "```\n**a** `b` # c\n[d](https://e.f)\n", "text\n```\n# h\n> q\n**b**", "`a` ```\nb", "```\n```\n```",
        "```\n```\n```\n```", "a```", "a\n ```\nb\n ```\nc\n ```\nd", "````\ncode\n````", "````\ncode", "~~~\ncode\n~~~",
        "| a | b |\n|---|---|\n| 1 | 2 |", "- one\n- two\n- three", "1. one\n2) two", "- [ ] todo\n- [x] done"
    ]

    static let pieces: [String] = [
        "alpha", "beta gamma", "snake_case_name", "2 ** 3", "a*b*c", "x_y", "👋", "👨‍👩‍👧‍👦", "e\u{301}", "🇦🇪", "日本語",
        " ", " ", " ", "\t", "\n", "\n", "\n", "\r\n", "\n\n", ". ", ", ",
        "**", "__", "~~", "||", "`", "``", "```", "```swift\n", "```\n", "\n```\n", "\n```", "*", "_", "~", "|",
        "# ", "## ", "### Heading", "\n# Title\n", "> ", "\n> quoted text\n", "\n- item", "\n1. item", "\n  - nested",
        "[", "](", ")", "(", "]", "[docs](https://example.com)", "[wiki](https://en.wikipedia.org/wiki/Swift_(programming_language))",
        "[Roman](tg://user?id=42)", "[bad](ftp://x)", "[x](y)", "https://telegram.org", "www.example.com/path?q=1", "mail@example.com",
        "http://a.b/c", "`code`", "`https://a.b/c`", "`let x = 1`", "**bold**", "__italic__", "~~strike~~", "||spoiler||",
        "**bold __nested__ text**", "__a **b** c__", "**unclosed", "__unclosed", "closed**", "`open",
        "\n| a | b |\n|---|---|\n| 1 | 2 |\n", "$x^2$", "\\(a\\)", "$$", "\n```python\nprint('hi')\n```\n", "\n```\nplain\n```", "    indented"
    ]

    static let inline: [String] = pieces.filter { !$0.contains("\n") }

    static func generated(seed: UInt64 = 0x5EED_2026_1111, count: Int = 420) -> [String] {
        var random = MarkdownRandom(state: seed)
        var result: [String] = []
        for index in 0 ..< count {
            var text = ""
            if index % 35 == 34 {
                while text.utf16.count < 4096 {
                    text += random.pick(inline)
                }
            } else {
                let parts = 1 + random.below(index % 3 == 0 ? 28 : 12)
                for _ in 0 ..< parts {
                    text += random.pick(pieces)
                }
            }
            result.append(text)
        }
        return result
    }

    static func all() -> [String] {
        return existing + edges + generated()
    }

    static func describe(_ input: String, links: Bool = true, display: Bool = false) -> String {
        let parsed = AIAssistantMarkdown.parse(input, display: display)
        let text = parsed.text.utf16.map { String($0, radix: 16) }.joined(separator: " ")
        let entities = parsed.entities.filter { links || $0.type != .Url }.map { "\($0.range.lowerBound)-\($0.range.upperBound):\($0.type)" }.joined(separator: ";")
        return text + "|" + entities + "|" + (AIAssistantMarkdown.wantsPage(input) ? "page" : "text")
    }

    static func digest(_ lines: [String]) -> UInt64 {
        var hash: UInt64 = 0xCBF29CE484222325
        for line in lines {
            for byte in line.utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x100000001B3
            }
            hash = (hash ^ 0xFF) &* 0x100000001B3
        }
        return hash
    }

    static func reply(size: Int, longLine: Bool) -> String {
        var random = MarkdownRandom(state: 0xBEEF)
        let sentences = [
            "The parser walks the reply once and collects **bold**, __italic__ and `inline code` ranges as it goes. ",
            "See the [documentation](https://core.telegram.org/api/entities) or https://telegram.org/blog for details. ",
            "A value like snake_case_name or 2 * 3 stays as it is, and so does a lone [bracket or a stray ` mark. ",
            "Каждое обновление 👋 приходит целиком, so offsets are counted in UTF-16 units — even for 👨‍👩‍👧‍👦. ",
            "Call `AIAssistantMarkdown.parse(_:)` again when the text grows; ~~nothing~~ is kept between calls. "
        ]
        var text = "# Streaming replies\n\n"
        var section = 0
        var addedLongLine = !longLine
        while text.utf16.count < size {
            section += 1
            text += "## Section \(section)\n\n"
            for _ in 0 ..< 3 {
                text += random.pick(sentences)
            }
            text += "\n\n"
            if section == 1 {
                text += "```swift\nlet parsed = AIAssistantMarkdown.parse(text)\nfor entity in parsed.entities {\n    print(entity.range, entity.type) // *not* bold, `not` code\n}\n```\n\n"
            }
            if section == 2 {
                text += "| Kind | Marker | Entity |\n|---|---|---|\n| Bold | `**` | Bold |\n| Italic | `__` | Italic |\n| Code | backtick | Code |\n\n"
                if !addedLongLine {
                    addedLongLine = true
                    while text.utf16.count < size / 4 + 4096 {
                        text += random.pick(sentences)
                    }
                    text += "\n\n"
                }
            }
            if section == 3 {
                text += "```bash\ncd packages/LocalAgent\nswift build --build-tests 2>&1 | grep -E \"error|Build complete\"\n```\n\n"
            }
            for item in 0 ..< 4 {
                text += "- Item \(item + 1): " + random.pick(sentences) + "\n"
            }
            text += "\n> " + random.pick(sentences) + "\n\n"
            text += "1. First step with `code`\n2. Second step with [a link](https://example.com/path_(x))\n\n"
        }
        return text
    }
}

final class AIAssistantMarkdownCorpusTests: LocalAgentTestCase {
    private func types(_ input: String) -> [MessageTextEntityType] {
        return AIAssistantMarkdown.parse(input).entities.map(\.type)
    }

    func testUnclosedFenceIsCodeToTheEnd() {
        let parsed = AIAssistantMarkdown.parse("Run:\n```swift\nlet a = *b* + __c__ + **d** # `e` [x](https://e.com)", display: true)
        XCTAssertEqual(parsed.text, "Run:\nlet a = *b* + __c__ + **d** # `e` [x](https://e.com)")
        XCTAssertEqual(parsed.entities.map(\.type), [.Pre(language: "swift")])
        XCTAssertEqual(parsed.entities.first?.range, 5 ..< (parsed.text as NSString).length)
    }

    func testAMessageToSendKeepsAnUnclosedFenceAsText() {
        let parsed = AIAssistantMarkdown.parse("Notes:\n``` is three backticks\nPing [Roman](tg://user?id=42) **now**")
        XCTAssertEqual(parsed.text, "Notes:\n``` is three backticks\nPing Roman now")
        XCTAssertEqual(parsed.entities.count, 2)
        XCTAssertEqual(parsed.entities.last?.type, .Bold)
        if case .TextMention? = parsed.entities.first?.type {
        } else {
            XCTFail("the mention after an unclosed fence is lost: \(parsed.entities)")
        }
        XCTAssertEqual(AIAssistantMarkdown.parse("```").text, "```", "a message that is only a fence is not sent empty")
        XCTAssertEqual(AIAssistantMarkdown.parse("x\n``").text, "x\n``")
        XCTAssertEqual(AIAssistantMarkdown.parse("x\n`").text, "x\n`")
        for body in ["```\ncode", "```bash\necho **hi**\n", "intro\n```py\n# not a heading", "```swift", "done\n```"] {
            let sent = AIAssistantMarkdown.parse(body)
            XCTAssertTrue(sent.text.contains("```"), body)
            XCTAssertFalse(sent.entities.contains { entity in
                if case .Pre = entity.type {
                    return true
                }
                return false
            }, body)
        }
        let closed = "Run:\n```bash\necho hi\n```\nDone"
        XCTAssertEqual(AIAssistantMarkdown.parse(closed).text, AIAssistantMarkdown.parse(closed, display: true).text)
        XCTAssertEqual(AIAssistantMarkdown.parse(closed).entities, AIAssistantMarkdown.parse(closed, display: true).entities)
    }

    func testAReplyStillArrivingShowsNoHalfWrittenFence() {
        let head = "Intro **b**\n"
        let opener = "```python\n"
        let code = "x = 1\ny = `2`"
        let closer = "\n```"
        let openerCharacters = Array(opener)
        for length in 1 ... openerCharacters.count {
            let parsed = AIAssistantMarkdown.parse(head + String(openerCharacters[0 ..< length]), display: true)
            XCTAssertEqual(parsed.text, "Intro b\n", "\(length) characters of the opening fence")
            XCTAssertEqual(parsed.entities.map(\.type), [.Bold], "\(length) characters of the opening fence")
        }
        let closerCharacters = Array(closer)
        for length in 0 ... closerCharacters.count {
            let parsed = AIAssistantMarkdown.parse(head + opener + code + String(closerCharacters[0 ..< length]), display: true)
            XCTAssertEqual(parsed.text, "Intro b\n" + code, "\(length) characters of the closing fence")
            XCTAssertEqual(parsed.entities.map(\.type), [.Bold, .Pre(language: "python")], "\(length) characters of the closing fence")
        }
        XCTAssertEqual(AIAssistantMarkdown.parse("`", display: true).text, "")
        XCTAssertEqual(AIAssistantMarkdown.parse("``", display: true).text, "")
        XCTAssertEqual(AIAssistantMarkdown.parse("  ``", display: true).text, "  ")
        XCTAssertEqual(AIAssistantMarkdown.parse("a `", display: true).text, "a `", "a mark inside a line is not a fence on its way")
        XCTAssertEqual(AIAssistantMarkdown.parse("a\n```", display: true).text, "a\n")
        XCTAssertEqual(AIAssistantMarkdown.parse("use `x`", display: true).entities.map(\.type), [.Code])
        XCTAssertEqual(AIAssistantMarkdown.parse("```one two", display: true).text, "")
        XCTAssertEqual(AIAssistantMarkdown.parse("```one two\nthree", display: true).text, "one two\nthree")
    }

    func testAFinishedReplyKeepsTheMarksItEndsWith() {
        for ending in ["`", "``", "  ``"] {
            let input = "Two backticks open inline code:\n" + ending
            XCTAssertEqual(AIAssistantMarkdown.parse(input, display: true, arriving: false).text, input, "nothing more is coming, so these are the reply's own characters")
            XCTAssertNotEqual(AIAssistantMarkdown.parse(input, display: true).text, input, "while the reply arrives they may be a fence on its way")
            XCTAssertEqual(AIAssistantMarkdown.parse(input, arriving: false).text, AIAssistantMarkdown.parse(input).text, "a message to send never holds anything back")
        }
        let cut = "Run:\n```swift\nlet a = 1"
        let finished = AIAssistantMarkdown.parse(cut, display: true, arriving: false)
        XCTAssertEqual(finished.text, "Run:\nlet a = 1")
        XCTAssertEqual(finished.entities.map(\.type), [.Pre(language: "swift")], "a reply stopped inside a code block is still shown as code")
        let closed = "Run:\n```bash\necho hi\n```\nDone"
        XCTAssertEqual(AIAssistantMarkdown.parse(closed, display: true, arriving: false).text, AIAssistantMarkdown.parse(closed, display: true).text)
        XCTAssertEqual(AIAssistantMarkdown.parse(closed, display: true, arriving: false).entities, AIAssistantMarkdown.parse(closed, display: true).entities)
    }

    func testUnclosedFenceMatchesTheClosedOne() {
        let bodies = ["```\ncode", "```bash\necho **hi**\n", "intro\n```py\n# not a heading\n> not a quote\n\n", "```swift\n👋 __x__\n\n\n", "a\n  ```js\n  let x = `y`;", "\t```\n\t[a](https://b.c)", "```one two\nthree", "a\r\n```c\r\nint *p;\r\n"]
        for body in bodies {
            let open = AIAssistantMarkdown.parse(body, display: true)
            let closed = AIAssistantMarkdown.parse(body + "```", display: true)
            XCTAssertEqual(open.text, closed.text, body)
            XCTAssertEqual(open.entities, closed.entities, body)
            XCTAssertEqual(open.entities.last?.range.upperBound, (open.text as NSString).length, body)
        }
    }

    func testStreamingInsideAFenceNeverShowsInlineFormatting() {
        let head = "Intro **b**\n"
        let opener = "```python\n"
        let code = "x = a * b ** c\n# not a heading\n__init__ = `tick` ~~s~~ ||p||\n[l](https://x.y) https://z.w\n> q"
        let full = head + opener + code + "\n```\nEnd"
        let final = AIAssistantMarkdown.parse(full, display: true)
        XCTAssertEqual(final.entities.map(\.type), [.Bold, .Pre(language: "python")])
        let characters = Array(code)
        for length in 1 ... characters.count {
            let shown = String(characters[0 ..< length])
            let parsed = AIAssistantMarkdown.parse(head + opener + shown, display: true)
            var expected = shown
            while expected.hasSuffix("\n") {
                expected.removeLast()
            }
            XCTAssertEqual(parsed.text, "Intro b\n" + expected, shown)
            XCTAssertEqual(parsed.entities.map(\.type), expected.isEmpty ? [.Bold] : [.Bold, .Pre(language: "python")], shown)
            XCTAssertTrue(final.text.hasPrefix(parsed.text), shown)
        }
    }

    func testUnclosedFenceEdges() {
        XCTAssertEqual(AIAssistantMarkdown.parse("```", display: true).text, "")
        XCTAssertEqual(AIAssistantMarkdown.parse("done\n```", display: true).text, "done\n")
        XCTAssertEqual(AIAssistantMarkdown.parse("```swift\n", display: true).text, "")
        XCTAssertEqual(AIAssistantMarkdown.parse("```swift\n", display: true).entities, [])
        XCTAssertEqual(AIAssistantMarkdown.parse("```swift", display: true).text, "", "the name of the language is not shown as code while it is still arriving")
        XCTAssertEqual(AIAssistantMarkdown.parse("```swift", display: true).entities, [])
        let twice = AIAssistantMarkdown.parse("```a\none\n```\nmid\n```b\ntwo", display: true)
        XCTAssertEqual(twice.text, "one\nmid\ntwo")
        XCTAssertEqual(twice.entities.map(\.type), [.Pre(language: "a"), .Pre(language: "b")])
        XCTAssertEqual(twice.entities.map(\.range), [0 ..< 3, 8 ..< 11])
        let emoji = AIAssistantMarkdown.parse("👋\n```\n👨‍👩‍👧‍👦 **x**", display: true)
        XCTAssertEqual(emoji.text, "👋\n👨‍👩‍👧‍👦 **x**")
        XCTAssertEqual(emoji.entities.map(\.range), [3 ..< 20])
    }

    func testUnclosedFenceInsideALineStaysText() {
        for input in ["Use ``` to open a block, **then** close it.", "a``` b", "- ```\ncode", "`a` ```\nb"] {
            let parsed = AIAssistantMarkdown.parse(input, display: true)
            XCTAssertEqual(parsed.text, AIAssistantMarkdown.parse(input).text, input)
            XCTAssertTrue(parsed.text.contains("```"), input)
            XCTAssertFalse(parsed.entities.contains(where: { entity in
                if case .Pre = entity.type {
                    return true
                }
                return false
            }), input)
        }
        XCTAssertEqual(types("Use ``` to open a block, **then** close it."), [.Bold])
    }

    func testClosedFencesKeepTheirOutput() {
        let golden: [(String, String, [MessageTextEntityType], [Range<Int>])] = [
            ("```\ncode\n```", "code", [.Pre(language: nil)], [0 ..< 4]),
            ("```swift\nlet a = **b**\n```\n**c**", "let a = **b**\nc", [.Pre(language: "swift"), .Bold], [0 ..< 13, 14 ..< 15]),
            ("x ``` y ``` z", "x  y  z", [.Pre(language: nil)], [2 ..< 5]),
            ("```two words\ncode\n```", "two words\ncode", [.Pre(language: nil)], [0 ..< 14]),
            ("``````", "", [], []),
            ("```a```b```c", "ab```c", [.Pre(language: nil)], [0 ..< 1]),
            ("x ``` y", "x ``` y", [], []),
            ("  ```\n  code\n  ```", "    code\n  ", [.Pre(language: nil)], [2 ..< 11]),
            ("```\n# h\n> q\n`c`\n```\n# t", "# h\n> q\n`c`\nt", [.Pre(language: nil), .Bold], [0 ..< 11, 12 ..< 13])
        ]
        for (input, text, types, ranges) in golden {
            let parsed = AIAssistantMarkdown.parse(input)
            XCTAssertEqual(parsed.text, text, input)
            XCTAssertEqual(parsed.entities.map(\.type), types, input)
            XCTAssertEqual(parsed.entities.map(\.range), ranges, input)
        }
    }

    func testGeneratedCorpusKeepsItsOutput() throws {
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let inputs = MarkdownCorpus.all()
        XCTAssertGreaterThanOrEqual(inputs.count, 500)
        var digests: [Bool: (plain: UInt64, fenced: UInt64)] = [:]
        var endingInCode = 0
        for display in [false, true] {
            var plain: [String] = []
            var fenced: [String] = []
            for input in inputs {
                let parsed = AIAssistantMarkdown.parse(input, display: display)
                let length = (parsed.text as NSString).length
                var previous = 0
                for entity in parsed.entities {
                    XCTAssertFalse(entity.range.isEmpty, input)
                    XCTAssertGreaterThanOrEqual(entity.range.lowerBound, previous, input)
                    XCTAssertLessThanOrEqual(entity.range.upperBound, length, input)
                    previous = entity.range.upperBound
                }
                XCTAssertLessThanOrEqual(length, (input as NSString).length, input)
                let marked = parsed.entities.filter { $0.type != .Url }.map(\.range)
                let links = detector.matches(in: parsed.text, options: [], range: NSRange(location: 0, length: length)).map { $0.range.location ..< $0.range.location + $0.range.length }
                XCTAssertEqual(parsed.entities.filter { $0.type == .Url }.map(\.range), links.filter { link in !marked.contains(where: { $0.overlaps(link) }) }, input)
                if input.contains("```") {
                    fenced.append(MarkdownCorpus.describe(input, links: false, display: display))
                    if display, case .Pre = parsed.entities.last?.type, parsed.entities.last?.range.upperBound == length, !input.hasSuffix("`") {
                        let closed = AIAssistantMarkdown.parse(input + "```", display: true)
                        XCTAssertEqual(Array(parsed.text.utf16), Array(closed.text.utf16), input)
                        XCTAssertEqual(parsed.entities, closed.entities, input)
                        endingInCode += 1
                    }
                } else {
                    plain.append(MarkdownCorpus.describe(input, links: false, display: display))
                    if !input.hasSuffix("`"), !input.contains("](tg://user?id=-") {
                        let other = AIAssistantMarkdown.parse(input, display: !display)
                        XCTAssertEqual(Array(parsed.text.utf16), Array(other.text.utf16), input)
                        XCTAssertEqual(parsed.entities, other.entities, input)
                    }
                }
            }
            XCTAssertGreaterThanOrEqual(plain.count, 150)
            XCTAssertGreaterThanOrEqual(fenced.count, 150)
            digests[display] = (MarkdownCorpus.digest(plain), MarkdownCorpus.digest(fenced))
        }
        XCTAssertGreaterThanOrEqual(endingInCode, 40)
        XCTAssertEqual(digests[false]?.plain, 3583744134615757525, "a message to send changed for inputs without a fence")
        XCTAssertEqual(digests[false]?.fenced, 14255272717469350977, "a message to send changed for inputs with a fence")
        XCTAssertEqual(digests[true]?.plain, 13462790262421254419, "a reply on screen changed for inputs without a fence")
        XCTAssertEqual(digests[true]?.fenced, 5677791294929446506, "a reply on screen changed for inputs with a fence")
    }

    func testGoldenFile() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LOCALAGENT_MARKDOWN_GOLDEN"], let mode = environment["LOCALAGENT_MARKDOWN_GOLDEN_MODE"] else {
            throw XCTSkip("set LOCALAGENT_MARKDOWN_GOLDEN and LOCALAGENT_MARKDOWN_GOLDEN_MODE=write|compare")
        }
        let url = URL(fileURLWithPath: path)
        let extra = environment["LOCALAGENT_MARKDOWN_GOLDEN_EXTRA"].flatMap { Int($0) } ?? 0
        let inputs = MarkdownCorpus.all() + MarkdownCorpus.generated(seed: 0xD1FF, count: extra)
        let current = inputs.map { MarkdownCorpus.describe($0) }
        if mode == "write" {
            let rows = zip(inputs, current).map { [$0, $1] }
            try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]).write(to: url)
            print("MARKDOWN-GOLDEN wrote \(rows.count) inputs to \(path)")
            return
        }
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String]] ?? []
        XCTAssertEqual(rows.count, inputs.count)
        var same = 0
        var closedLikeFence = 0
        var trailingBacktickFence = 0
        var emptyFence = 0
        var unexplained: [String] = []
        var report: [String] = []
        for (index, row) in rows.enumerated() where index < inputs.count && row.count == 2 {
            let input = inputs[index]
            XCTAssertEqual(Array(row[0].utf16), Array(input.utf16), "corpus is not deterministic at \(index)")
            if row[1] == current[index] {
                same += 1
                continue
            }
            let parsed = AIAssistantMarkdown.parse(input)
            let reachesEnd: Bool
            if case .Pre = parsed.entities.last?.type, parsed.entities.last?.range.upperBound == (parsed.text as NSString).length {
                reachesEnd = true
            } else {
                reachesEnd = false
            }
            let pageSame = row[1].hasSuffix("|page") == current[index].hasSuffix("|page")
            var kind = "UNEXPLAINED"
            if input.contains("```") && pageSame {
                if !input.hasSuffix("`") {
                    let closed = AIAssistantMarkdown.parse(input + "```")
                    if Array(closed.text.utf16) == Array(parsed.text.utf16) && closed.entities == parsed.entities {
                        kind = "unclosed fence, same as closed"
                        closedLikeFence += 1
                    }
                } else if reachesEnd {
                    kind = "unclosed fence, text ends with a backtick"
                    trailingBacktickFence += 1
                } else if input.hasSuffix("```") {
                    let units = Array(input.utf16.dropLast(3))
                    let head = AIAssistantMarkdown.parse(String(utf16CodeUnits: units, count: units.count))
                    if Array(head.text.utf16) == Array(parsed.text.utf16) && head.entities == parsed.entities {
                        kind = "unclosed fence with nothing after it"
                        emptyFence += 1
                    }
                }
            }
            if kind == "UNEXPLAINED" {
                unexplained.append(input)
            }
            report.append("#\(index) \(kind)\ninput: \(input.debugDescription)\nbefore: \(row[1])\nafter:  \(current[index])\n")
        }
        try report.joined(separator: "\n").write(to: url.deletingLastPathComponent().appendingPathComponent("differences.txt"), atomically: true, encoding: .utf8)
        print("MARKDOWN-GOLDEN inputs \(inputs.count) same \(same) unclosed-fence-as-closed \(closedLikeFence) unclosed-fence-trailing-backtick \(trailingBacktickFence) unclosed-fence-empty \(emptyFence) unexplained \(unexplained.count)")
        XCTAssertEqual(unexplained, [])
    }

    func testBenchmark() throws {
        guard ProcessInfo.processInfo.environment["LOCALAGENT_MARKDOWN_BENCH"] != nil else {
            throw XCTSkip("set LOCALAGENT_MARKDOWN_BENCH=1")
        }
        func time(_ runs: Int, _ body: () -> Void) -> (best: Double, median: Double) {
            var samples: [Double] = []
            for _ in 0 ..< runs {
                let start = DispatchTime.now().uptimeNanoseconds
                body()
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            samples.sort()
            return (samples[0], samples[samples.count / 2])
        }
        func line(_ name: String, _ result: (best: Double, median: Double)) {
            print("MARKDOWN-BENCH \(name): best \(String(format: "%.3f", result.best)) ms, median \(String(format: "%.3f", result.median)) ms")
        }
        let reply = MarkdownCorpus.reply(size: 10 * 1024, longLine: true)
        let longest = reply.split(separator: "\n").map { $0.utf16.count }.max() ?? 0
        print("MARKDOWN-BENCH reply: \(reply.utf16.count) UTF-16 units, longest line \(longest), entities \(AIAssistantMarkdown.parse(reply).entities.count)")
        var sink = 0
        line("parse 10 KB reply", time(30) {
            sink += AIAssistantMarkdown.parse(reply).entities.count
        })
        line("wantsPage 10 KB reply", time(30) {
            sink += AIAssistantMarkdown.wantsPage(reply) ? 1 : 0
        })
        let streamed = Array(MarkdownCorpus.reply(size: 6 * 1024, longLine: false))
        var prefixes: [String] = []
        var length = 40
        while length < streamed.count {
            prefixes.append(String(streamed[0 ..< length]))
            length += 40
        }
        prefixes.append(String(streamed))
        print("MARKDOWN-BENCH stream: \(streamed.count) characters, \(prefixes.count) prefixes")
        line("parse every 40-character prefix of 6 KB", time(10) {
            for prefix in prefixes {
                sink += AIAssistantMarkdown.parse(prefix, display: true).entities.count
            }
        })
        line("parse + wantsPage every 40-character prefix of 6 KB", time(10) {
            for prefix in prefixes {
                sink += AIAssistantMarkdown.parse(prefix, display: true).entities.count
                sink += AIAssistantMarkdown.wantsPage(prefix) ? 1 : 0
            }
        })
        let brackets = String(repeating: "[a `b **c __d ~~e ||f ", count: 190)
        line("parse 4 KB line of unclosed markers", time(10) {
            sink += AIAssistantMarkdown.parse(brackets).entities.count
        })
        let text = AIAssistantMarkdown.parse(reply).text
        line("NSDataDetector create", time(30) {
            sink += (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)) == nil ? 0 : 1
        })
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            line("NSDataDetector matches in parsed reply", time(30) {
                sink += detector.matches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length)).count
            })
        }
        XCTAssertGreaterThan(sink, 0)
    }
}

final class AIAssistantMarkdownLinkTests: LocalAgentTestCase {
    private func packed(_ namespace: PeerId.Namespace, _ id: Int64) -> Int64 {
        return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id)).toInt64()
    }

    private func isPeerLink(_ entity: MessageTextEntity) -> Bool {
        switch entity.type {
        case .TextUrl, .TextMention:
            return true
        default:
            return false
        }
    }

    private let kinds: [(namespace: PeerId.Namespace, id: Int64, link: String, message: String)] = [
        (Namespaces.Peer.CloudUser, 42, "tg://openmessage?user_id=42", "&message_id=7"),
        (Namespaces.Peer.CloudUser, 7_000_000_001, "tg://openmessage?user_id=7000000001", "&message_id=7"),
        (Namespaces.Peer.CloudGroup, 4001, "tg://openmessage?chat_id=4001", "&message_id=7"),
        (Namespaces.Peer.CloudGroup, 5_000_000_123, "tg://openmessage?chat_id=5000000123", "&message_id=7"),
        (Namespaces.Peer.CloudChannel, 1_234_567_890, "tg://privatepost?channel=1234567890", "&post=7"),
        (Namespaces.Peer.CloudChannel, 6_000_000_777, "tg://privatepost?channel=6000000777", "&post=7")
    ]

    func testChatLinksOpenEachKindOfChat() {
        XCTAssertNotEqual(packed(Namespaces.Peer.CloudUser, 7_000_000_001), 7_000_000_001, "a large user id is packed differently from its bare value")
        for kind in kinds {
            let chat = packed(kind.namespace, kind.id)
            let plain = AIAssistantMarkdown.parse("Open [Test](tg://chat?id=\(chat)) now", display: true)
            XCTAssertEqual(plain.text, "Open Test now", kind.link)
            XCTAssertEqual(plain.entities, [MessageTextEntity(range: 5 ..< 9, type: .TextUrl(url: kind.link))], kind.link)
            let atMessage = AIAssistantMarkdown.parse("Open [Test](tg://chat?id=\(chat)&message=7) now", display: true)
            XCTAssertEqual(atMessage.text, "Open Test now", kind.link)
            XCTAssertEqual(atMessage.entities, [MessageTextEntity(range: 5 ..< 9, type: .TextUrl(url: kind.link + kind.message))], kind.link)
        }
    }

    func testAChatOrPersonAddressWrittenWithoutATitleStillOpens() {
        for kind in kinds {
            let chat = packed(kind.namespace, kind.id)
            let written = "tg://chat?id=\(chat)"
            let parsed = AIAssistantMarkdown.parse("Telegram macOS: \(written)", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "Telegram macOS: \(written)", kind.link)
            XCTAssertEqual(parsed.entities, [MessageTextEntity(range: 16 ..< 16 + written.utf16.count, type: .TextUrl(url: kind.link))], kind.link)
            let atMessage = AIAssistantMarkdown.parse("Open \(written)&message=7 now", display: true, arriving: false)
            XCTAssertEqual(atMessage.entities, [MessageTextEntity(range: 5 ..< 5 + written.utf16.count + 10, type: .TextUrl(url: kind.link + kind.message))], kind.link)
        }
        let user = packed(Namespaces.Peer.CloudUser, 7_000_000_001)
        let person = AIAssistantMarkdown.parse("Ask tg://user?id=\(user).", display: true, arriving: false)
        XCTAssertEqual(person.text, "Ask tg://user?id=\(user).")
        XCTAssertEqual(person.entities, [MessageTextEntity(range: 4 ..< 4 + "tg://user?id=\(user)".utf16.count, type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_000_000_001))))])
        let upper = AIAssistantMarkdown.parse("TG://Chat?ID=\(packed(Namespaces.Peer.CloudGroup, 4001))", display: true, arriving: false)
        XCTAssertEqual(upper.entities.map(\.type), [.TextUrl(url: "tg://openmessage?chat_id=4001")])
    }

    func testAnAddressStillBeingWrittenIsNotALinkUntilItIsWhole() {
        let chat = packed(Namespaces.Peer.CloudChannel, 1_234_567_890)
        let whole = "Telegram macOS: tg://chat?id=\(chat)"
        for cut in 16 ... whole.count {
            let parsed = AIAssistantMarkdown.parse(String(whole.prefix(cut)), display: true)
            XCTAssertEqual(parsed.entities, [], "\(cut)")
        }
        let followed = AIAssistantMarkdown.parse(whole + " is the chat", display: true)
        XCTAssertEqual(followed.entities.map(\.type), [.TextUrl(url: "tg://privatepost?channel=1234567890")])
        let finished = AIAssistantMarkdown.parse(whole, display: true, arriving: false)
        XCTAssertEqual(finished.entities.map(\.type), [.TextUrl(url: "tg://privatepost?channel=1234567890")])
        XCTAssertEqual(AIAssistantMarkdown.parse("See tg://settings/priv", display: true).entities, [])
        XCTAssertEqual(AIAssistantMarkdown.parse("See tg://settings/privacy now", display: true).entities.map(\.type), [.Url])
        XCTAssertEqual(AIAssistantMarkdown.parse("See https://example.com/pa", display: true).entities.map(\.type), [.Url])
    }

    func testAnAddressThatDoesNotResolveStaysPlainText() {
        let secret = packed(Namespaces.Peer.SecretChat, 5)
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        for written in ["tg://chat?id=abc", "tg://chat?id=0", "tg://chat?id=\(secret)", "tg://chat?id=\(group)&post=7", "tg://chat/?id=\(group)", "tg://user?id=\(group)", "tg://user?id=-5", "tg://user/?id=5"] {
            let parsed = AIAssistantMarkdown.parse("Open \(written) now", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "Open \(written) now", written)
            XCTAssertEqual(parsed.entities, [], written)
        }
        let sent = AIAssistantMarkdown.parse("Open tg://chat?id=\(group) now")
        XCTAssertFalse(sent.entities.contains(where: isPeerLink))
    }

    func testChatLinksThatDoNotResolveShowOnlyTheTitle() {
        let user = packed(Namespaces.Peer.CloudUser, 42)
        let secret = packed(Namespaces.Peer.SecretChat, 5)
        let unknownNamespace = (5 << 32) | 9
        let targets = [
            "tg://chat?id=", "tg://chat?id=abc", "tg://chat?id=-5", "tg://chat?id=+5", "tg://chat?id=0", "tg://chat?id=4x", "tg://chat?id=99999999999999999999",
            "tg://chat?id=\(Int64.max)", "tg://chat?id=\(secret)", "tg://chat?id=\(unknownNamespace)", "tg://chat?id=\(packed(Namespaces.Peer.CloudChannel, 0))",
            "tg://chat?id=\(user)&message=0", "tg://chat?id=\(user)&message=-1", "tg://chat?id=\(user)&message=abc", "tg://chat?id=\(user)&message=",
            "tg://chat?id=\(user)&message=2147483648", "tg://chat?id=\(user)&post=7", "tg://chat?id=\(user)&message=7&message=8", "tg://chat?id=\(user)&"
        ]
        for target in targets {
            let parsed = AIAssistantMarkdown.parse("Open [Test](\(target)) now", display: true)
            XCTAssertEqual(parsed.text, "Open Test now", target)
            XCTAssertEqual(parsed.entities, [], target)
        }
    }

    func testAppLinksPassTheSafetyFilter() {
        for target in ["tg://settings/privacy", "tg://settings", "tg://resolve?domain=gif&start=x", "t.me/durov", "t.me/addstickers/Animals", "tg://openmessage?user_id=42", "tg://privatepost?channel=1234&post=7"] {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: target))], target)
        }
        for target in ["tg://login?code=12345", "tg://settings/passcode", "tg://settings/privacy/two_step", "tg://passport?bot_id=1", "tg://proxy?server=x", "t.me/socks?server=x", "t.me/login/12345", "TG://LOGIN?code=1"] {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [], target)
        }
        let web = AIAssistantMarkdown.parse("See [this](https://t.me/durov/5).")
        XCTAssertEqual(web.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: "https://t.me/durov/5"))])
    }

    func testOtherTargetsStayAsWritten() {
        for target in ["ftp://x", "y", "javascript:alert", "file:///etc/passwd", "tg://settings privacy", "t.me/a b", "mailto:a@b.c", "tg:settings"] {
            let input = "See [this](\(target))."
            for display in [false, true] {
                let parsed = AIAssistantMarkdown.parse(input, display: display, arriving: false)
                XCTAssertEqual(parsed.text, input, target)
                XCTAssertFalse(parsed.entities.contains(where: isPeerLink), target)
            }
        }
        let mention = AIAssistantMarkdown.parse("[Roman](tg://user?id=42) and [chat](tg://user?id=-5) said hi")
        XCTAssertEqual(mention.text, "Roman and [chat](tg://user?id=-5) said hi")
        XCTAssertEqual(mention.entities.first, MessageTextEntity(range: 0 ..< 5, type: .TextMention(peerId: PeerId(42))))
        let large = packed(Namespaces.Peer.CloudUser, 7_000_000_001)
        let person = AIAssistantMarkdown.parse("[Roman](tg://user?id=\(large))")
        XCTAssertEqual(person.entities, [MessageTextEntity(range: 0 ..< 5, type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_000_000_001))))])
    }

    func testLinkRangesCountUtf16Units() {
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        let channel = packed(Namespaces.Peer.CloudChannel, 1_234_567_890)
        let titles = ["Тест 👨‍👩‍👧‍👦", "Канал 🇦🇪", "Скрыто 👋"]
        let input = "👋 **Готово**: [\(titles[0])](tg://chat?id=\(group)) и [\(titles[1])](tg://chat?id=\(channel)&message=5), [\(titles[2])](tg://login?code=1) 🙂"
        let parsed = AIAssistantMarkdown.parse(input, display: true, arriving: false)
        XCTAssertEqual(parsed.text, "👋 Готово: \(titles[0]) и \(titles[1]), \(titles[2]) 🙂")
        let text = parsed.text as NSString
        let links = parsed.entities.filter(isPeerLink)
        XCTAssertEqual(links.map(\.type), [.TextUrl(url: "tg://openmessage?chat_id=4001"), .TextUrl(url: "tg://privatepost?channel=1234567890&post=5")])
        for (link, title) in zip(links, titles) {
            XCTAssertEqual(text.substring(with: NSRange(location: link.range.lowerBound, length: link.range.count)), title)
            XCTAssertEqual(link.range.count, title.utf16.count)
        }
        XCTAssertEqual(parsed.entities.first, MessageTextEntity(range: 3 ..< 9, type: .Bold))
    }

    func testAHalfWrittenLinkIsNeverALink() {
        let chat = packed(Namespaces.Peer.CloudUser, 7_000_000_001)
        let reply = "Go to [Test](tg://chat?id=\(chat)&message=71) and [Roman](tg://user?id=42), [Privacy](tg://settings/privacy)."
        let whole: [MessageTextEntityType] = [.TextUrl(url: "tg://openmessage?user_id=7000000001&message_id=71"), .TextMention(peerId: PeerId(42)), .TextUrl(url: "tg://settings/privacy")]
        let units = Array(reply.utf16)
        for length in 0 ... units.count {
            let prefix = String(utf16CodeUnits: Array(units[0 ..< length]), count: length)
            let parsed = AIAssistantMarkdown.parse(prefix, display: true, arriving: true)
            let text = parsed.text as NSString
            for entity in parsed.entities {
                XCTAssertLessThanOrEqual(entity.range.upperBound, text.length, prefix)
                if isPeerLink(entity) {
                    XCTAssertTrue(whole.contains(entity.type), "\(entity.type) in \(prefix)")
                } else if entity.type == .Url {
                    let shown = text.substring(with: NSRange(location: entity.range.lowerBound, length: entity.range.count))
                    XCTAssertFalse(shown.hasPrefix("tg://"), "a half-written app link is clickable: \(prefix)")
                }
            }
        }
        let finished = AIAssistantMarkdown.parse(reply, display: true, arriving: false)
        XCTAssertEqual(finished.text, "Go to Test and Roman, Privacy.")
        XCTAssertEqual(finished.entities.map(\.type), whole)
        let web = AIAssistantMarkdown.parse("[x](https://exa", display: true, arriving: true)
        XCTAssertEqual(web.text, "[x](https://exa")
        XCTAssertEqual(web.entities, [MessageTextEntity(range: 4 ..< 15, type: .Url)], "a half-written web link reads as it did before")
        let sent = AIAssistantMarkdown.parse("[x](tg://settings/priv")
        XCTAssertEqual(sent.entities, [MessageTextEntity(range: 4 ..< 22, type: .Url)], "a message to send keeps what the link detector finds")
    }

    func testMessagesToSendKeepAppLinksAsWritten() {
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        for target in ["tg://chat?id=\(group)", "tg://chat?id=\(group)&message=7", "tg://settings/privacy", "tg://resolve?domain=durov", "t.me/durov", "tg://login?code=1", "tg://openmessage?user_id=42"] {
            let input = "Open [Test](\(target)) now"
            let parsed = AIAssistantMarkdown.parse(input)
            XCTAssertEqual(parsed.text, input, target)
            XCTAssertFalse(parsed.entities.contains(where: isPeerLink), target)
        }
        let mention = AIAssistantMarkdown.parse("[Roman](tg://user?id=42) see [site](https://t.me/login/5)")
        XCTAssertEqual(mention.text, "Roman see site")
        XCTAssertEqual(mention.entities, [MessageTextEntity(range: 0 ..< 5, type: .TextMention(peerId: PeerId(42))), MessageTextEntity(range: 10 ..< 14, type: .TextUrl(url: "https://t.me/login/5"))])
    }

    func testLinkFormsAreReadInAnyCase() {
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        let user = packed(Namespaces.Peer.CloudUser, 7_000_000_001)
        let chat = AIAssistantMarkdown.parse("[Test](TG://Chat?ID=\(group)&Message=7)", display: true, arriving: false)
        XCTAssertEqual(chat.entities, [MessageTextEntity(range: 0 ..< 4, type: .TextUrl(url: "tg://openmessage?chat_id=4001&message_id=7"))])
        let person = AIAssistantMarkdown.parse("[Roman](Tg://User?id=\(user))", display: true, arriving: false)
        XCTAssertEqual(person.entities, [MessageTextEntity(range: 0 ..< 5, type: .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_000_000_001))))])
        for target in ["tg://user?id=\(group)", "tg://user?id=-5", "tg://user/?id=5", "tg://user", "tg://chat/?id=\(group)", "tg://chat", "TG://CHAT?x=1", "tg://chat?id=\(group)&message=7&thread=2"] {
            let parsed = AIAssistantMarkdown.parse("Open [Test](\(target)) now", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "Open Test now", target)
            XCTAssertEqual(parsed.entities, [], target)
        }
    }

    func testDocumentServiceEntitiesKeepExistingDisplaySecurityPolicy() {
        for target in ["tg://login?code=12345", "https://t.me/proxy?server=example.org&port=443", "tg://lo%67in?code=1", "tg://settings/pass%63ode", "https://login.t.me/12345", "tg://resolve?domain=TelegramPassport", "https://user@t.me/proxy?server=x", "tg://oauth?token=abc"] {
            let reply = DocumentInlineMarkdown(text: "Continue", entities: [.init(range: 0..<8, type: .TextUrl(url: target))], wantsPage: false)
            XCTAssertTrue(AIAssistantMarkdown.filteredDisplay(reply).entities.isEmpty, target)
        }
        for target in ["https://example.org", "https://t.me/durov", "tg://settings/privacy", "tg://openmessage?user_id=42", "tg://user?id=42"] {
            let reply = DocumentInlineMarkdown(text: "Continue", entities: [.init(range: 0..<8, type: .TextUrl(url: target))], wantsPage: false)
            XCTAssertEqual(AIAssistantMarkdown.filteredDisplay(reply).entities.count, 1, target)
        }
    }

    func testRepliesNeverCarryAClickableSecurityLink() {
        for target in ["tg://resolve?domain=telegrampassport&scope=a&public_key=b&bot_id=1", "tg://resolve?domain=TelegramPassport", "https://t.me/login/12345", "http://t.me/socks?server=x", "https://telegram.me/proxy?server=x", "tg://lo%67in?code=1", "tg://settings/pass%63ode", "tg://login?token=abc"] {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [], target)
        }
        for written in ["tg://login?token=abc", "https://t.me/login/12345", "tg://chat?id=abc", "tg://chat/?id=5", "tg://user?id=4294967301", "TG://LOGIN?code=1", "tg://settings/passcode"] {
            for text in ["Open \(written) now", "<\(written)>", "[x](<\(written)>)", "[x]( \(written) )"] {
                let parsed = AIAssistantMarkdown.parse(text, display: true, arriving: false)
                XCTAssertFalse(parsed.entities.contains(where: { $0.type == .Url || isPeerLink($0) }), text)
            }
        }
        let plain = AIAssistantMarkdown.parse("Open tg://settings/privacy or https://t.me/durov or https://example.com now", display: true, arriving: false)
        XCTAssertEqual(plain.entities.filter { $0.type == .Url }.count, 3)
    }

    func testSecurityLinksAreJudgedTheWayTheAppReadsThem() {
        let secret = "00112233445566778899aabbccddeeff"
        let live = [
            "tg://socks5?server=1.2.3.4&port=1080",
            "tg://proxyx?server=1.2.3.4&port=443&secret=\(secret)",
            "tg://socks:1?server=1.2.3.4&port=1080",
            "tg://loginx?code=12345",
            "tg://login-qr?code=12345",
            "tg://login\u{200b}?code=1",
            "tg://passportx?bot_id=1&scope=a&public_key=b&nonce=c",
            "tg://setlanguagex?lang=evil",
            "tg://confirmphonex?phone=1&hash=2",
            "tg://oauth?token=abc",
            "tg://webproxy?server=example.com&secret=\(secret)",
            "tg://sendgrams?to=EQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM9c&amount=5",
            "tg://settings/devices/terminate-sessions",
            "tg://settings/change-number",
            "tg://settings/privacy/two-step",
            "tg://settings/privacy/email",
            "https://t.me/socks5?server=1.2.3.4&port=1080",
            "https://t.me/proxyfoo?server=1.2.3.4&port=443&secret=\(secret)",
            "https://t.me/confirmphonex?phone=1&hash=2",
            "https://t.me/setlanguage/evil",
            "https://t.me/webproxy?server=example.com&secret=\(secret)",
            "https://proxy.t.me/?server=1.2.3.4&port=443&secret=\(secret)",
            "https://socks.t.me/?server=1.2.3.4&port=1080",
            "https://setlanguage.t.me/evil",
            "https://confirmphone.t.me/?phone=1&hash=2",
            "https://login.t.me/12345",
            "http://telegram.dog/proxy?server=1.2.3.4&port=443"
        ]
        for target in live {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [], target)
            XCTAssertNil(AIAssistantMarkdown.pageLink(target), target)
            let bare = AIAssistantMarkdown.parse("Open \(target) now", display: true, arriving: false)
            XCTAssertEqual(bare.entities, [], target)
        }
        for written in ["HTTPS://t.me/proxy?server=1.2.3.4&port=443", "Https://t.me/setlanguage/evil", "HTTP://PROXY.T.ME/?server=1.2.3.4&port=443", "Tg://Socks5?server=1.2.3.4&port=1080", "tg:login?code=1", "TG:/login?code=1"] {
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
            for text in ["See [this](\(written)).", "Open \(written) now", "<\(written)>"] {
                let parsed = AIAssistantMarkdown.parse(text, display: true, arriving: false)
                XCTAssertEqual(parsed.entities, [], text)
            }
        }
        for written in ["telegram.me/proxy?server=1.2.3.4&port=443", "proxy.t.me/?server=1.2.3.4&port=443", "t.me/socks?server=1.2.3.4&port=1080", "telegram.dog/login/12345"] {
            let parsed = AIAssistantMarkdown.parse("Open \(written) now", display: true, arriving: false)
            XCTAssertEqual(parsed.entities, [], written)
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
        }
    }

    func testHostsWrittenInDisguiseAreReadAsTheAppReadsThem() {
        let secret = "00112233445566778899aabbccddeeff"
        let targets = [
            "https://t\u{3002}me/webproxy?server=example.com&secret=\(secret)",
            "https://t\u{ff61}me/webproxy?server=example.com&secret=\(secret)",
            "https://t.\u{ff4d}\u{ff45}/webproxy?server=example.com&secret=\(secret)",
            "https://t%2Eme/webproxy?server=example.com&secret=\(secret)&x=%ff",
            "https://%74.me/webproxy?server=example.com&secret=\(secret)&x=%ff",
            "https://t%2Eme/webproxy?server=example.com&secret=\(secret)&x=%",
            "https://t.me:443/socks?server=1.2.3.4&port=1080",
            "https://user@t.me/proxy?server=1.2.3.4&port=443",
            "https://t\u{3002}me/socks?server=1.2.3.4&port=1080"
        ]
        for target in targets {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.entities, [], target)
            XCTAssertNil(AIAssistantMarkdown.pageLink(target), target)
            let bare = AIAssistantMarkdown.parse("Open \(target) now", display: true, arriving: false)
            for entity in bare.entities {
                let piece = (bare.text as NSString).substring(with: NSRange(location: entity.range.lowerBound, length: entity.range.count))
                XCTAssertFalse(piece.contains("server=") || piece.contains("me/"), "\(piece) in \(target)")
                XCTAssertNil(LocalAgentActionDispatcher.blockedAppLink(piece), "\(piece) in \(target)")
            }
        }
    }

    func testWalletLinksAreNeverClickable() {
        let targets = [
            "tg://ton-connect?v=2&id=abc&r=%7B%7D",
            "tg://resolve?domain=sendgrams&startapp=tonconnect-abc",
            "https://t.me/sendgrams?v=2&id=abc&r=%7B%7D",
            "https://t.me:443/sendgrams?v=2&id=abc&r=%7B%7D",
            "https://user@t.me/sendgrams?v=2&id=abc&r=%7B%7D",
            "https://t.\u{ff4d}\u{ff45}/sendgrams?v=2&id=abc&r=%7B%7D",
            "https://t.me/wallet?startapp=tonconnect-abc",
            "tg://sendgrams?to=durov&amount=5"
        ]
        for target in targets {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.entities, [], target)
            XCTAssertNil(AIAssistantMarkdown.pageLink(target), target)
        }
        for written in ["tc://?v=2&id=abc&r=%7B%7D", "telegram://ton-connect?v=2&id=abc&r=%7B%7D", "ton://transfer/EQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM9c?amount=5"] {
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
            for text in ["Open \(written) now", "<\(written)>", "See [this](\(written))."] {
                XCTAssertEqual(AIAssistantMarkdown.parse(text, display: true, arriving: false).entities, [], text)
            }
        }
    }

    func testPageLinksThatResolveIntoAppLinksAreDropped() {
        for written in ["//socks.t.me/?server=1.2.3.4&port=1080", "//proxy.t.me/?server=1.2.3.4&port=443&secret=00112233445566778899aabbccddeeff", "//setlanguage.t.me/evil", "//confirmphone.t.me/?phone=1&hash=2", "//sendgrams.t.me/?to=durov&amount=5", "file://socks.t.me/?server=1.2.3.4&port=1080", "file://setlanguage.t.me/evil"] {
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
        }
        for written in ["file:///private/tmp/page/notes.md", "file:///private/tmp/page/doc.md#part", "//example.com/a"] {
            XCTAssertEqual(AIAssistantMarkdown.pageLink(written), written, written)
        }
    }

    func testAnIdOfAnUnknownKindOfChatIsNeverALink() {
        for chat in [Int64(7) << 32, Int64(4) << 32 | 5, Int64(6) << 32 | 77] {
            XCTAssertNil(TelegramAgentEnvironment.peerId(chat), "\(chat)")
            let bare = AIAssistantMarkdown.parse("Open tg://chat?id=\(chat) now", display: true, arriving: false)
            XCTAssertEqual(bare.entities, [], "\(chat)")
            let titled = AIAssistantMarkdown.parse("See [this](tg://chat?id=\(chat)).", display: true, arriving: false)
            XCTAssertEqual(titled.text, "See this.", "\(chat)")
            XCTAssertEqual(titled.entities, [], "\(chat)")
        }
        XCTAssertNotNil(TelegramAgentEnvironment.peerId(packed(Namespaces.Peer.CloudChannel, 1_234_567_890)))
    }

    func testALinkEncodedMoreThanOnceIsReadTheWayTelegramWouldReadIt() {
        let passport = "tg://resolve?domain=telegram%2570assport&scope=a&public_key=b&bot_id=9999999999999999%2539&payload=c"
        XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink(passport), "passport")
        let parsed = AIAssistantMarkdown.parse("See [this](\(passport)).", display: true, arriving: false)
        XCTAssertEqual(parsed.text, "See this.")
        XCTAssertEqual(parsed.entities, [])
        XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink("tg://%2573ettings/%2570assword"), "password")
        XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink("https://t.me/%252573ocks?server=1.2.3.4&port=1080"), "socks")
        XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink("tg://privatepost?channel=9999999999999999%2539&post=1"), "unreadable")
        XCTAssertTrue(LocalAgentActionDispatcher.parsedAppLinks(LocalAgentActionDispatcher.appLinkForms("tg://passport?scope=a&public_key=b&bot_id=9999999999999999%2539&payload=c")).isEmpty)
    }

    func testAnOrdinaryLinkWithALongNumberStaysALink() {
        for target in ["https://support.meta.com/help/17900000000000000001", "https://t.me/share/url?url=https://x.com/user/status/1790000000000000000", "https://t.me/somebot?start=12345678901234567", "https://x.com/user/status/1790000000000000000?ref=t.me", "tg://msg_url?url=https://x.com/user/status/1790000000000000000"] {
            XCTAssertNil(LocalAgentActionDispatcher.blockedAppLink(target), target)
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: target))], target)
        }
        for target in ["https://t.me/c/12345678901234567/5", "https://user@t.me:443/c/12345678901234567/5", "tg://user?id=12345678901234567", "tg://openmessage?user_id=42&message_id=12345678901234567", "tg://privatepost/12345678901234567"] {
            XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink(target), "unreadable", target)
        }
    }

    func testATelegramSchemeAddressIsNeverClickable() {
        for written in ["telegram://resolve?domain=durov", "TELEGRAM://settings/privacy", "telegram://msg_url?url=https://example.com", "telegram:resolve?domain=durov"] {
            XCTAssertNotNil(LocalAgentActionDispatcher.blockedAppLink(written), written)
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
            for text in ["Open \(written) now", "<\(written)>", "See [this](\(written))."] {
                XCTAssertEqual(AIAssistantMarkdown.parse(text, display: true, arriving: false).entities, [], text)
            }
        }
        XCTAssertNil(LocalAgentActionDispatcher.blockedAppLink("https://telegram.org/blog"))
    }

    func testAWrittenAddressOpensOnlyWhenTheWholeNumberIsShown() {
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        let written = "tg://chat?id=\(group)"
        for tail in ["\u{200b}77 now", "\u{feff}5", "\u{0660}", "abc"] {
            let parsed = AIAssistantMarkdown.parse("Open \(written)\(tail)", display: true, arriving: false)
            XCTAssertFalse(parsed.entities.contains(where: isPeerLink), tail)
        }
        for tail in ["", ".", ", then", ") and", "\n", " now", "\"", "!"] {
            let parsed = AIAssistantMarkdown.parse("Open \(written)\(tail)", display: true, arriving: false)
            XCTAssertEqual(parsed.entities.map(\.type), [.TextUrl(url: "tg://openmessage?chat_id=4001")], tail.debugDescription)
        }
    }

    func testOnlyTheWalletAddressItselfIsTreatedAsTheWallet() {
        for target in ["https://t.me/sendgrams_news", "https://t.me/sendgramsfan/5", "https://sendgramsfan.t.me/", "tg://resolve?domain=sendgrams_news"] {
            XCTAssertNil(LocalAgentActionDispatcher.blockedAppLink(target), target)
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: target))], target)
        }
        for target in ["tg://resolve?domain=sendgrams", "tg://resolve?domain=SendGrams&to=durov", "https://t.me/sendgrams/", "https://t.me/SENDGRAMS?to=durov", "https://sendgrams.t.me/?to=durov&amount=5"] {
            XCTAssertEqual(LocalAgentActionDispatcher.blockedAppLink(target), "wallet", target)
        }
    }

    func testALinkWithAnIdTooLongToReadIsShownAsItsTitle() {
        for target in ["tg://resolve?domain=telegram%70assport&scope=a&public_key=b&bot_id=9223372036854775807&payload=c", "tg://privatepost?channel=99999999999999999999&post=1", "https://t.me/c/12345678901234567890/5"] {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [], target)
        }
        let post = AIAssistantMarkdown.parse("See [this](https://x.com/user/status/1790000000000000000).", display: true, arriving: false)
        XCTAssertEqual(post.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: "https://x.com/user/status/1790000000000000000"))])
    }

    func testOrdinaryLinksThatOnlyMentionASecurityWordStayLinks() {
        for target in ["https://t.me/durov?start=login", "https://t.me/email", "https://t.me/addstickers/login", "https://t.me/share/url?url=https://x.y/login", "https://t.me/proxyme", "https://t.me/passcode_news/5", "tg://resolve?domain=durov&start=login", "tg://settings/privacy", "tg://settings/devices", "tg://settings/language", "https://example.com/login", "https://proxy.example.com/?server=1.2.3.4&port=443", "https://telegram.org/blog/passport", "https://example.com/sendgrams?id=1", "https://ton.org/wallets"] {
            let parsed = AIAssistantMarkdown.parse("See [this](\(target)).", display: true, arriving: false)
            XCTAssertEqual(parsed.text, "See this.", target)
            XCTAssertEqual(parsed.entities, [MessageTextEntity(range: 4 ..< 8, type: .TextUrl(url: target))], target)
            XCTAssertEqual(AIAssistantMarkdown.pageLink(target), target, target)
            let bare = AIAssistantMarkdown.parse("Open \(target) now", display: true, arriving: false)
            XCTAssertEqual(bare.entities.map(\.type), [.Url], target)
        }
    }

    func testMessagesToSendReadLinksExactlyAsBefore() {
        for input in ["[Bob](TG://USER?ID=42)", "[Bob](Tg://user?id=42)", "[Bob](tg://user?id=-5)", "[x](HTTPS://example.com)", "[x](tg://socks5?server=1.2.3.4&port=1080)"] {
            let parsed = AIAssistantMarkdown.parse(input)
            XCTAssertEqual(parsed.text, input, input)
            XCTAssertFalse(parsed.entities.contains(where: isPeerLink), input)
        }
        let kept = AIAssistantMarkdown.parse("[site](https://t.me/proxy?server=1.2.3.4&port=443) and https://proxy.t.me/?server=1.2.3.4&port=443")
        XCTAssertEqual(kept.entities.map(\.type), [.TextUrl(url: "https://t.me/proxy?server=1.2.3.4&port=443"), .Url])
    }

    func testAStreamOfHalfWrittenLinksIsReadInLinearTime() {
        let small = String(repeating: "[a](tg://x ", count: 2_000)
        let large = String(repeating: "[a](tg://x ", count: 20_000)
        let started = Date()
        XCTAssertEqual(AIAssistantMarkdown.parse(small, display: true, arriving: true).entities, [])
        let first = Date().timeIntervalSince(started)
        let again = Date()
        XCTAssertEqual(AIAssistantMarkdown.parse(large, display: true, arriving: true).entities, [])
        let second = Date().timeIntervalSince(again)
        XCTAssertLessThan(second, max(first * 40, 2), "ten times the text took \(second / max(first, 0.0001)) times as long")
    }

    func testPageLinksAreFilteredAfterTheMarkdownIsRead() {
        let user = packed(Namespaces.Peer.CloudUser, 7_000_000_001)
        let group = packed(Namespaces.Peer.CloudGroup, 4001)
        let channel = packed(Namespaces.Peer.CloudChannel, 1_234_567_890)
        let shown: [(String, String)] = [
            ("tg://user?id=\(user)", "tg://user?id=7000000001"),
            ("Tg://User?id=\(user)", "tg://user?id=7000000001"),
            ("tg://user?id=42", "tg://user?id=42"),
            ("tg://chat?id=\(user)", "tg://openmessage?user_id=7000000001"),
            ("tg://chat?id=\(group)&message=3", "tg://openmessage?chat_id=4001&message_id=3"),
            ("TG://chat?id=\(channel)", "tg://privatepost?channel=1234567890"),
            ("tg://settings/privacy", "tg://settings/privacy"),
            ("t.me/durov", "https://t.me/durov"),
            ("T.me/durov/5", "https://T.me/durov/5"),
            ("https://example.com/a_(b)", "https://example.com/a_(b)"),
            ("https://t.me/durov", "https://t.me/durov"),
            ("#heading", "#heading"),
            ("notes.md", "notes.md"),
            ("../other/file.md#part", "../other/file.md#part"),
            ("mailto:a@b.c", "mailto:a@b.c"),
            ("ftp://x", "ftp://x")
        ]
        for (written, expected) in shown {
            XCTAssertEqual(AIAssistantMarkdown.pageLink(written), expected, written)
        }
        for written in ["tg://login?code=1", "tg://login?token=abc", "TG://LOGIN?code=1", "tg://settings/passcode", "tg://chat?id=abc", "tg://chat/?id=\(group)", "tg://user?id=-5", "tg://user?id=\(group)", "tg://resolve?domain=telegrampassport&scope=a", "https://t.me/login/12345", "t.me/socks?server=x", "tg://lo%67in?code=1"] {
            XCTAssertNil(AIAssistantMarkdown.pageLink(written), written)
        }
    }
}
