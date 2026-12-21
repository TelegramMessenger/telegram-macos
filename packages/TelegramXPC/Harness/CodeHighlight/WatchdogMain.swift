import Foundation
import Darwin
import CodeHighlightNative
import CodeHighlightXPC

@main
struct WatchdogHarness {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else { _exit(64) }
        let marker = FileMarker(path: arguments[2])
        CodeHighlightCrashMarker.install()
        FileMarker.mirrorCrashesToFiles()
        CodeHighlightWatchdog.shared.start()
        CodeHighlightWatchdog.shared.guarded(marker: marker) {
            switch arguments[1] {
            case "stall":
                while true { usleep(10_000) }
            case "crash":
                raise(SIGSEGV)
            default:
                let patterns = ["nested": "^(a+)+$", "alternatives": "^(a|aa)+$", "repetition": "^(a+a+)+$", "words": "^([a-zA-Z]+)*$"]
                guard let pattern = patterns[arguments[1]] else { _exit(66) }
                let grammar = makeGrammar(pattern: pattern)
                let tokenizer = CHCreate(Array(grammar), grammar.count)
                guard tokenizer != 0 else { _exit(67) }
                let text = Array((String(repeating: "a", count: CodeHighlightLimits.maximumCodeBytes - 1) + "!").utf8)
                var output = [UInt32](repeating: 0, count: 16_384 * 3)
                let count = CHTokenize(tokenizer, text, text.count, "javascript", &output, 16_384)
                CHDestroy(tokenizer)
                print("native_result=\(count)")
                fflush(stdout)
            }
        }
        _exit(0)
    }

    static func makeGrammar(pattern: String) -> Data {
        var data = Data()
        func byte(_ value: UInt8) { data.append(value) }
        func word(_ value: UInt16) { byte(UInt8(value & 255)); byte(UInt8(value >> 8)) }
        func string(_ value: String) { byte(UInt8(value.utf8.count)); data.append(contentsOf: value.utf8) }
        word(1)
        string("/\(pattern)/,,")
        word(1)
        byte(1)
        string("keyword")
        byte(1)
        word(0)
        word(1)
        string("javascript")
        string("JavaScript")
        word(0)
        return data
    }
}
