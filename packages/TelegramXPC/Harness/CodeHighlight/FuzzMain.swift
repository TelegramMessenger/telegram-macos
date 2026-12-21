import Foundation
import Darwin
import CodeHighlightXPC

private struct CodeFixture {
    let name: String
    let language: String
    let text: String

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

@main
struct FuzzHarness {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count == 2, arguments[1] == "--count" {
            print(CodeFixture.fuzz.count)
            return
        }
        guard arguments.count == 4, let index = Int(arguments[1]) else { _exit(64) }
        let fixture = CodeFixture.fuzz[index]
        let marker = FileMarker(path: arguments[2])
        CodeHighlightCrashMarker.install()
        FileMarker.mirrorCrashesToFiles()
        CodeHighlightWatchdog.shared.start()
        let start = DispatchTime.now().uptimeNanoseconds
        var accepted = false
        CodeHighlightWatchdog.shared.guarded(marker: marker) {
            guard let grammar = try? Data(contentsOf: URL(fileURLWithPath: arguments[3])),
                  let tokenizer = CodeHighlightTokenizer(grammarData: grammar) else { _exit(66) }
            if let data = tokenizer.tokenize(language: fixture.language, code: fixture.text) {
                guard CodeHighlightLimits.decode(data, code: fixture.text) != nil else { _exit(67) }
                accepted = true
            }
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print(String(format: "%@ %@ %.3f", fixture.name, accepted ? "validated" : "rejected", elapsed))
        fflush(stdout)
        _exit(0)
    }
}
