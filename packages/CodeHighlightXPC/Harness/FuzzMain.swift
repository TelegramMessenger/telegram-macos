import Foundation
import Darwin
import CodeHighlightXPC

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
        let descriptor = open(arguments[2], O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        guard descriptor >= 0, ftruncate(descriptor, 4096) == 0,
              let mapping = mmap(nil, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), mapping != MAP_FAILED else { _exit(65) }
        close(descriptor)
        let marker = mapping.assumingMemoryBound(to: UInt32.self)
        marker.pointee = 0
        CodeHighlightCrashMarker.install()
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
