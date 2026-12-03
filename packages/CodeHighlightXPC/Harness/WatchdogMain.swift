import Foundation
import Darwin
import CodeHighlightNative
import CodeHighlightXPC

@main
struct WatchdogHarness {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else { _exit(64) }
        let descriptor = open(arguments[2], O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        guard descriptor >= 0, ftruncate(descriptor, 4096) == 0,
              let mapping = mmap(nil, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), mapping != MAP_FAILED else { _exit(65) }
        close(descriptor)
        let marker = mapping.assumingMemoryBound(to: UInt32.self)
        marker.pointee = 0
        CodeHighlightCrashMarker.install()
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
                guard let tokenizer = grammar.withUnsafeBytes({ CHCreate($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) else { _exit(67) }
                let text = Array((String(repeating: "a", count: CodeHighlightLimits.maximumCodeBytes - 1) + "!").utf8)
                var output = [UInt32](repeating: 0, count: 16_384 * 3)
                let count = text.withUnsafeBufferPointer { text in
                    "javascript".withCString { language in
                        CHTokenize(tokenizer, text.baseAddress, text.count, language, &output, 16_384)
                    }
                }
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
