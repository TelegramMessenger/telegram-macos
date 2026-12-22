import AudioDecodeCore
import AudioDecodeXPC
import CodeHighlightXPC
import Foundation
import IsolatedServiceChecks
import IsolatedServiceProbes
import IsolatedXPC
import LoomCompilerXPC
import LoomCore
import PlatformMac

typealias Outcome = Result<Data, IsolatedServiceError>

var failed = 0

func check(_ isTrue: Bool, _ message: String) {
    print((isTrue ? "PASS " : "FAIL ") + message)
    if !isTrue { failed += 1 }
}

func helperPID(_ name: String) -> pid_t? {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-i", "-f", Bundle.main.bundlePath + "/Contents/XPCServices/\(name).xpc/"]
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return nil }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let found = String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
    return found.count == 1 ? found[0] : nil
}

final class Answers<Value> {
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var values: [Value] = []

    func add(_ value: Value) {
        lock.withLock { values.append(value) }
        arrived.signal()
    }

    func wait(_ count: Int, seconds: TimeInterval = 15) -> [Value] {
        let limit = DispatchTime.now() + seconds
        while lock.withLock({ values.count }) < count, arrived.wait(timeout: limit) == .success {}
        return lock.withLock { values }
    }
}

func killMidRequest(_ name: String, warmUp: () -> Bool, first: () -> Void, next: () -> Void, results: () -> (first: [Bool], next: [Bool])) {
    check(warmUp(), "\(name): answers before the kill")
    guard let old = helperPID(name) else { return check(false, "\(name): one helper process") }
    kill(old, SIGSTOP)
    first()
    next()
    Thread.sleep(forTimeInterval: 0.2)
    kill(old, SIGKILL)
    let started = Date(), outcome = results(), seconds = Date().timeIntervalSince(started)
    check(!outcome.first.isEmpty && !outcome.first.contains(true), "\(name): each request it was running failed once \(outcome.first)")
    check(outcome.next == [true], "\(name): the next request succeeded \(outcome.next) after \(String(format: "%.2f", seconds)) s")
    let new = helperPID(name)
    check(new != nil && new != old, "\(name): it ran in a new process \(old) -> \(new ?? 0)")
}

func highlighting() {
    let client = CodeHighlightClient(cachesResults: false)
    CodeHighlightClient.log = { print("     " + $0) }
    func highlight(_ code: String, _ language: String = "swift") -> [CodeHighlightSpan]? {
        let answers = Answers<[CodeHighlightSpan]?>()
        client.highlight(code: code, language: language, completion: answers.add)
        return answers.wait(1).first ?? nil
    }
    for (language, code) in [("swift", "import Foundation\nlet value = [1, 2, 3].map { $0 * 2 }\n"), ("python", "def fib(n):\n    return n if n < 2 else fib(n - 1)\n"),
                             ("javascript", "const add = (a, b) => a + b; // sum\n")] {
        let spans = highlight(code, language)
        check((spans?.count ?? 0) > 3, "CodeHighlightService: \(language) has \(spans?.count ?? -1) spans")
    }
    let first = Answers<[CodeHighlightSpan]?>(), next = Answers<[CodeHighlightSpan]?>()
    killMidRequest("CodeHighlightService", warmUp: { highlight("let warm = 1") != nil },
                   first: { client.highlight(code: "let killed = 1", language: "swift", completion: first.add) },
                   next: { client.highlight(code: "let next = 1", language: "swift", completion: next.add) },
                   results: { (first.wait(1).map { $0 != nil }, next.wait(1).map { $0 != nil }) })
    fuzz()
}

func fuzz() {
    let service = Platform.current.isolatedService(.codeHighlight)
    var counts: [String: Int] = [:], slowest = 0.0, slowestRecovery = 0.0
    for sample in FuzzSample.all {
        guard let request = CodeHighlightRequest(code: sample.code, language: sample.language) else {
            counts["refused by the app", default: 0] += 1
            continue
        }
        let answers = Answers<Outcome>(), started = Date()
        service.submit(.codeHighlight, payload: request.payload, timeout: 10, completion: answers.add)
        let result = answers.wait(1).first
        slowest = max(slowest, Date().timeIntervalSince(started))
        switch result {
        case .success?: counts["highlighted", default: 0] += 1
        case .failure(.rejected(.unsupportedInput))?: counts["rejected", default: 0] += 1
        case .failure(.timeLimitExceeded)?, .failure(.connectionLost)?:
            counts["helper stopped", default: 0] += 1
            let recovery = Answers<Outcome>(), restarted = Date()
            service.submit(.codeHighlight, payload: CodeHighlightRequest(code: "let a = 1", language: "swift")!.payload, timeout: 10, completion: recovery.add)
            if case .success? = recovery.wait(1).first {} else { check(false, "fuzz \(sample.name): the next request") }
            slowestRecovery = max(slowestRecovery, Date().timeIntervalSince(restarted))
        default: check(false, "fuzz \(sample.name): \(String(describing: result))")
        }
    }
    let summary = counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
    check(slowest < 3 && counts["highlighted"] ?? 0 > 0, String(format: "fuzz: %@; slowest %.2f s, slowest recovery %.2f s", summary, slowest, slowestRecovery))
}

func audio() {
    func word(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    let samples = (0 ..< 8000).flatMap { word(Int(sin(Double($0) * 0.17) * 12000), 2) }
    let wav = Data(Array("RIFF".utf8) + word(36 + samples.count, 4) + Array("WAVEfmt ".utf8) + word(16, 4) + word(1, 2) + word(1, 2) + word(8000, 4)
        + word(16000, 4) + word(2, 2) + word(16, 2) + Array("data".utf8) + word(samples.count, 4) + samples)
    let client = AudioDecodeClient.shared
    check((try? client.decodeSync(wav, fileExtension: "wav"))?.count == 16 + 4 * 8000, "AudioDecodeService: decodes one second of sound")
    checkRejected(client, Data([0, 0, 0, 0x18]) + Data("ftypM4A ".utf8) + Data(repeating: 0x41, count: 200))
    let first = Answers<Bool>(), next = Answers<Bool>()
    func start(_ answers: Answers<Bool>) {
        DispatchQueue.global().async { answers.add((try? client.decodeSync(wav, fileExtension: "wav")) != nil) }
        Thread.sleep(forTimeInterval: 0.05)
    }
    killMidRequest("AudioDecodeService", warmUp: { (try? client.decodeSync(wav, fileExtension: "wav")) != nil }, first: { start(first) }, next: { start(next) },
                   results: { (first.wait(1), next.wait(1)) })
}

func compiler() {
    let client = LoomCompilerClient.shared
    func compile(_ source: String) -> Bool { (try? client.compile(source, prelude: nil, trust: .user)) != nil }
    let modules: LoomModuleResolver = { path, importer in
        LoomModuleSource(id: "documents/" + path.dropFirst(2), text: path == "./parts.loom" ? "import \"./detail.loom\"; component Tile { Text(caption) }" : "let caption = \"Linked\"")
    }
    check(compile("Text(\"warm\")"), "LoomCompileService: compiles a screen")
    let started = Date()
    check((try? client.compilePlugin("import parts from \"./parts.loom\"\nparts.Tile()", sourceID: "documents/main.loom", modules: modules)) != nil,
          String(format: "LoomCompileService: asks the app for two levels of modules (%.1f ms)", Date().timeIntervalSince(started) * 1000))
    let single = Date()
    for _ in 0 ..< 20 { _ = compile("Text(\"again\")") }
    print(String(format: "     LoomCompileService: %.2f ms per small compile", Date().timeIntervalSince(single) * 50))
    sharing(client)
    let slots = IsolatedHelper.loomCompile.maximumConcurrentRequests, first = Answers<Bool>(), next = Answers<Bool>()
    func start(_ answers: Answers<Bool>) {
        DispatchQueue.global().async { answers.add(compile("Text(\"a\")")) }
        Thread.sleep(forTimeInterval: 0.05)
    }
    killMidRequest("LoomCompileService", warmUp: { compile("Text(\"warm\")") }, first: { for _ in 0 ..< slots { start(first) } }, next: { start(next) },
                   results: { (first.wait(slots), next.wait(1)) })
}

func sharing(_ client: LoomCompilerClient) {
    let screen = "VStack {\n" + String(repeating: "Text(\"line\")\n", count: 3000) + "}", screens = 24
    func compile(_ marker: Int) -> Bool { (try? client.compile(screen + "\n//\(marker)", prelude: nil, trust: .user)) != nil }
    func seconds(_ body: () -> Void) -> Double {
        let started = Date()
        body()
        return Date().timeIntervalSince(started)
    }
    func warmUp(workers: Int, screens: Int, _ answers: Answers<Bool>) {
        let lock = NSLock()
        var next = 0
        for _ in 0 ..< workers {
            DispatchQueue.global(qos: .utility).async {
                while true {
                    let index = lock.withLock { () -> Int in
                        next += 1
                        return next
                    }
                    guard index <= screens else { return }
                    answers.add(compile(index + workers * 1000))
                }
            }
        }
    }
    func measure(_ workers: Int) -> (Bool, Double) {
        let answers = Answers<Bool>()
        let time = seconds {
            warmUp(workers: workers, screens: screens, answers)
            _ = answers.wait(screens, seconds: 60)
        }
        let results = answers.wait(screens, seconds: 0)
        return (results.count == screens && !results.contains(false), time)
    }
    let alone = seconds { _ = compile(0) }, rounds = (0 ..< 3).map { _ in (single: measure(1), shared: measure(3)) }
    let single = rounds.map(\.single.1).min()!, shared = rounds.map(\.shared.1).min()!
    check(rounds.allSatisfy { $0.single.0 && $0.shared.0 } && shared < single * 0.7,
          String(format: "LoomCompileService: three workers warm %d screens in %.0f ms, one needs %.0f ms", screens, shared * 1000, single * 1000))
    let background = Answers<Bool>(), waiting = 60, queued = 180
    warmUp(workers: waiting, screens: queued, background)
    Thread.sleep(forTimeInterval: 0.02)
    let user = seconds { check(DispatchQueue.global(qos: .userInitiated).sync { compile(-1) }, "LoomCompileService: a user compile during warm-up") }
    let finished = background.wait(0, seconds: 0).count
    check(finished < waiting / 2, String(format: "LoomCompileService: it took %.1f ms (%.1f ms alone) with %d of %d background screens done", user * 1000, alone * 1000, finished, queued))
    check(background.wait(queued, seconds: 60).filter { $0 }.count == queued, "LoomCompileService: the background screens finish")
}

func checkRejected(_ client: AudioDecodeClient, _ data: Data) {
    do {
        _ = try client.decodeSync(data, fileExtension: "m4a")
        check(false, "AudioDecodeService: a malformed file is rejected")
    } catch {
        check(error as? IsolatedServiceError == .rejected(.malformedInput), "AudioDecodeService: a malformed file is rejected (\(error))")
    }
}

func backend() {
    let backend = XPCIsolatedBackend(), checks = IsolatedBackendChecks(backend)
    let failures = checks.runAll()
    check(failures.isEmpty, "shared backend checks \(failures)")
    let service = checks.makeService(), file = CommandLine.arguments[1]
    check(isolated_probe_file(file) == 0, "the host reads its private file")
    let denied = checks.value(service, IsolatedFixture.file, file)
    check(denied == EPERM || denied == EACCES, "the helper cannot read it (\(denied ?? -1))")
    let port = UInt16(CommandLine.arguments[2])!
    check(isolated_probe_network(port) == 0, "the host connects to a local port")
    let refused = checks.value(service, IsolatedFixture.network, String(port))
    check(refused == EPERM || refused == EACCES, "the helper cannot connect to it (\(refused ?? -1))")
    let unsandboxed = XPCIsolatedBackend { _ in XPCIsolatedBackend.embeddedService("Unsandboxed") }
    let refusal = IsolatedBackendChecks(unsandboxed, startupTime: 3)
    let outcome = refusal.outcome(refusal.makeService())
    check(outcome == .failure(.connectionLost) || outcome == .failure(.unavailable), "a helper without a sandbox does not serve (\(String(describing: outcome)))")
}

struct FuzzSample {
    let name: String
    let language: String
    let code: String

    static let all: [FuzzSample] = {
        func times(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }
        var samples = [
            FuzzSample(name: "empty", language: "swift", code: ""),
            FuzzSample(name: "unknown language", language: "../../grammars.dat", code: "let x = 1"),
            FuzzSample(name: "huge language", language: times("x", 65536), code: "let x = 1"),
            FuzzSample(name: "huge code", language: "javascript", code: times("a", 65537)),
            FuzzSample(name: "nul", language: "swift", code: "let x = \"a\u{0}b\"\n"),
            FuzzSample(name: "unicode", language: "javascript", code: "const 👩🏽‍💻 = \"e\u{301} 🐻 你好\";\n"),
            FuzzSample(name: "nested quantifier", language: "regex", code: "^(a+)+$" + times("a", 30000) + "!"),
            FuzzSample(name: "overlapping alternation", language: "regex", code: "^(a|aa)+$" + times("a", 30000) + "!"),
            FuzzSample(name: "nested groups", language: "javascript", code: times("(", 20000) + "x" + times(")", 20000)),
            FuzzSample(name: "unterminated comment", language: "javascript", code: "/*" + times("*/*", 20000)),
            FuzzSample(name: "unterminated template", language: "javascript", code: "`" + times("${`", 18000)),
            FuzzSample(name: "unterminated markup", language: "markup", code: "<script type=\"" + times("<", 60000)),
            FuzzSample(name: "unterminated python", language: "python", code: "'''" + times("\\'", 30000)),
            FuzzSample(name: "yaml indentation", language: "yaml", code: times("  - &a [", 7000)),
        ]
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789{}[]()<>/\\\"'`:$#*+?=\n \u{0}🐻".unicodeScalars)
        let languages = ["swift", "javascript", "python", "markup", "css", "json", "regex", "yaml"]
        for index in 0 ..< 128 {
            var code = String.UnicodeScalarView()
            for _ in 0 ..< (index < 96 ? 32 + index * 31 : 8000 + (index - 96) * 1024) {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                code.append(alphabet[Int(state % UInt64(alphabet.count))])
            }
            samples.append(FuzzSample(name: "seed \(index)", language: languages[index % languages.count], code: String(code)))
        }
        return samples
    }()
}

setvbuf(stdout, nil, _IOLBF, 0)
MacPlatform.install()
DispatchQueue.global().asyncAfter(deadline: .now() + 240) {
    print("FAIL timed out")
    exit(2)
}
highlighting()
audio()
compiler()
backend()
print(failed == 0 ? "RESULT PASS" : "RESULT FAIL \(failed)")
exit(failed == 0 ? 0 : 1)
