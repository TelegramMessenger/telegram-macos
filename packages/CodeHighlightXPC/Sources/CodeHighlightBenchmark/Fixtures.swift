import Foundation

struct CodeFixture {
    let name: String
    let language: String
    let text: String

    static func typical(language: String, lines: Int, variant: Int = 0) -> CodeFixture {
        let body: String
        switch language {
        case "swift":
            body = "func item\(variant)(_ value: Int) -> String {\n    let label = \"item \\(value)\"\n    return value > 5 ? label : \"small\"\n}\n"
        case "python":
            body = "def item_\(variant)(value):\n    label = f\"item {value}\"\n    return label if value > 5 else \"small\"\n\n"
        default:
            body = "function item\(variant)(value) {\n    const label = `item ${value}`;\n    return value > 5 ? label : \"small\";\n}\n"
        }
        return CodeFixture(name: "\(language)-\(lines)", language: language, text: String(repeating: body, count: lines / 4))
    }

    static var fuzz: [CodeFixture] {
        var result = [
            CodeFixture(name: "empty", language: "swift", text: ""),
            CodeFixture(name: "unknown-language", language: "../../grammars.dat", text: "let x = 1"),
            CodeFixture(name: "huge-language", language: String(repeating: "x", count: 65536), text: "let x = 1"),
            CodeFixture(name: "huge-code", language: "javascript", text: String(repeating: "a", count: 65537)),
            CodeFixture(name: "nul", language: "swift", text: "let x = \"a\u{0}b\"\n"),
            CodeFixture(name: "unicode", language: "javascript", text: "const 👩🏽‍💻 = \"e\u{301} 🐻 你好\";\n"),
            CodeFixture(name: "nested-quantifier", language: "regex", text: "^(a+)+$" + String(repeating: "a", count: 30000) + "!"),
            CodeFixture(name: "overlapping-alternation", language: "regex", text: "^(a|aa)+$" + String(repeating: "a", count: 30000) + "!"),
            CodeFixture(name: "nested-groups", language: "javascript", text: String(repeating: "(", count: 20000) + "x" + String(repeating: ")", count: 20000)),
            CodeFixture(name: "unterminated-comment", language: "javascript", text: "/*" + String(repeating: "*/*", count: 20000)),
            CodeFixture(name: "unterminated-template", language: "javascript", text: "`" + String(repeating: "${`", count: 18000)),
            CodeFixture(name: "unterminated-markup", language: "markup", text: "<script type=\"" + String(repeating: "<", count: 60000)),
            CodeFixture(name: "unterminated-python", language: "python", text: "'''" + String(repeating: "\\'", count: 30000)),
            CodeFixture(name: "yaml-indentation", language: "yaml", text: String(repeating: "  - &a [", count: 7000)),
        ]
        var state: UInt64 = 0x9e3779b97f4a7c15
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789{}[]()<>/\\\"'`:$#*+?=\n \u{0}🐻".unicodeScalars)
        let languages = ["swift", "javascript", "python", "markup", "css", "json", "regex", "yaml"]
        for index in 0 ..< 128 {
            let size = index < 96 ? 32 + index * 31 : 8000 + (index - 96) * 1024
            var text = String.UnicodeScalarView()
            for _ in 0 ..< size {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                text.append(alphabet[Int(state % UInt64(alphabet.count))])
            }
            result.append(CodeFixture(name: "seed-\(index)", language: languages[index % languages.count], text: String(text)))
        }
        return result
    }
}
