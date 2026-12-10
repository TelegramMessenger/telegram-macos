import Foundation
import Darwin
import CodeHighlightXPC
import CodeHighlightServer

if Bundle.main.bundleURL.pathExtension == "xpc" {
    CodeHighlightService.run()
}

func elapsed(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

func statistics(_ values: [Double]) -> String {
    let sorted = values.sorted()
    return String(format: "p50=%.3fms p95=%.3fms mean=%.3fms", sorted[sorted.count / 2], sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))], values.reduce(0, +) / Double(values.count))
}

let anonymous = CommandLine.arguments.contains("--anonymous")
let cacheIdle = CommandLine.arguments.contains("--cache-idle")
let localOnly = CommandLine.arguments.contains("--local")
let fuzzOnly = CommandLine.arguments.contains("--fuzz-only")
let sampleCount = CommandLine.arguments.contains("--quick") ? 8 : 40
let grammarURL = Bundle.main.url(forResource: "grammars", withExtension: "dat")!
let grammar = try Data(contentsOf: grammarURL)
var service: CodeHighlightService?
var listener: NSXPCListener?
let client: CodeHighlightClient
if anonymous {
    let value = CodeHighlightService(grammarData: grammar, requiresSandbox: false)
    let endpointListener = NSXPCListener.anonymous()
    endpointListener.delegate = value
    endpointListener.resume()
    let endpoint = endpointListener.endpoint
    service = value
    listener = endpointListener
    client = CodeHighlightClient(cachesResults: cacheIdle) { NSXPCConnection(listenerEndpoint: endpoint) }
} else {
    client = CodeHighlightClient(cachesResults: cacheIdle) { NSXPCConnection(serviceName: "org.telegram.CodeHighlightBenchmark.Service") }
}

func remote(_ fixture: CodeFixture) -> [CodeHighlightSpan]? {
    precondition(!Thread.isMainThread)
    let finished = DispatchSemaphore(value: 0)
    var result: [CodeHighlightSpan]?
    client.highlight(code: fixture.text, language: fixture.language) {
        result = $0
        finished.signal()
    }
    guard finished.wait(timeout: .now() + 25) == .success else { fatalError("completion deadline: \(fixture.name)") }
    return result
}

func allocatedKiB() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return Int(stats.size_in_use / 1024)
}

func cacheIdleBenchmark() {
    let body = Array(repeating: "42", count: 1024).joined(separator: ",")
    func fixture(_ index: Int) -> CodeFixture {
        CodeFixture(name: "cached-json", language: "json", text: "{\"item\(index)\":[\(body)]}")
    }
    guard remote(fixture(-1)) != nil else { fatalError("warmup failed") }
    let baseline = allocatedKiB()
    let hold = TimeInterval(ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_BENCH_HOLD"] ?? "") ?? 0
    print("phase=baseline pid=\(getpid()) baselineKiB=\(baseline)")
    fflush(stdout)
    Thread.sleep(forTimeInterval: hold)
    var spanCount = 0
    let openMS = elapsed {
        for index in 0 ..< 128 {
            autoreleasepool {
                guard let spans = remote(fixture(index)) else { fatalError("decode failed") }
                spanCount += spans.count
            }
        }
    }
    let open = allocatedKiB()
    let idle = TimeInterval(ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_BENCH_IDLE"] ?? "") ?? 305
    print("phase=open openKiB=\(open) spans=\(spanCount) openMS=\(openMS)")
    fflush(stdout)
    Thread.sleep(forTimeInterval: idle)
    let afterIdle = allocatedKiB()
    print("phase=idle idleSeconds=\(idle) idleKiB=\(afterIdle) idleGrowthKiB=\(afterIdle - baseline)")
    fflush(stdout)
    Thread.sleep(forTimeInterval: hold)
}

func benchmark() {
    print("mode=\(localOnly ? "local-only" : (anonymous ? "anonymous-same-process-XPC" : "sandboxed-service-XPC")) samples=\(sampleCount) hostCache=disabled")
    var engine: CodeHighlightTokenizer?
    let grammarLoad = elapsed { engine = CodeHighlightTokenizer(grammarData: grammar) }
    guard let engine = engine else { fatalError("grammar load failed") }
    print(String(format: "grammarLoad=%.3fms bytes=%d", grammarLoad, grammar.count))
    for language in ["swift", "python", "javascript"] {
        for lines in [52, 100, 200] {
            let fixture = CodeFixture.typical(language: language, lines: lines)
            var localResult: Data?
            let localCold = elapsed { localResult = engine.tokenize(language: language, code: fixture.text) }
            guard let data = localResult, CodeHighlightLimits.decode(data, code: fixture.text) != nil else { fatalError("invalid native result") }
            var remoteResult: [CodeHighlightSpan]?
            let remoteCold = localOnly ? 0 : elapsed { remoteResult = remote(fixture) }
            if !localOnly && remoteResult == nil {
                print("service unavailable: \(fixture.name) cold=\(remoteCold)ms")
                exit(3)
            }
            var native: [Double] = [], remoteTimes: [Double] = []
            for index in 0 ..< sampleCount {
                let local = { native.append(elapsed { localResult = engine.tokenize(language: language, code: fixture.text) }) }
                let isolated = {
                    if !localOnly {
                        remoteTimes.append(elapsed { remoteResult = remote(fixture) })
                        guard remoteResult != nil else { fatalError("warm service failed: \(fixture.name)") }
                    }
                }
                if index % 2 == 0 { local(); isolated() } else { isolated(); local() }
            }
            print(String(format: "%@ bytes=%d spans=%d nativeCold=%.3fms serviceCold=%.3fms", fixture.name, fixture.text.utf8.count, data.count / 12, localCold, remoteCold))
            print("  native \(statistics(native))")
            if !localOnly { print("  service \(statistics(remoteTimes))") }
        }
    }
    for language in ["swift", "python", "javascript"] {
        let line = CodeFixture.typical(language: language, lines: 4).text
        let code = String(repeating: line, count: 60_000 / line.utf8.count)
        var durations: [Double] = []
        var result: Data?
        for _ in 0 ..< sampleCount {
            durations.append(elapsed { result = engine.tokenize(language: language, code: code) })
            precondition(result.flatMap { CodeHighlightLimits.decode($0, code: code) } != nil)
        }
        print("large \(language) bytes=\(code.utf8.count) spans=\((result?.count ?? 0) / 12) \(statistics(durations)) projected4xP95=\(String(format: "%.3fms", durations.sorted()[min(durations.count - 1, Int(Double(durations.count) * 0.95))] * 4))")
    }
    let chat = (0 ..< 20).map { CodeFixture.typical(language: ["swift", "python", "javascript"][$0 % 3], lines: 100, variant: $0) }
    var nativeChat: [Double] = [], serviceChat: [Double] = [], submitChat: [Double] = []
    for _ in 0 ..< sampleCount {
        nativeChat.append(elapsed {
            for fixture in chat { precondition(engine.tokenize(language: fixture.language, code: fixture.text) != nil) }
        })
        if !localOnly {
            let complete = DispatchGroup()
            let lock = NSLock()
            var successes = 0
            serviceChat.append(elapsed {
                submitChat.append(elapsed {
                    for fixture in chat {
                        complete.enter()
                        client.highlight(code: fixture.text, language: fixture.language) { value in
                            lock.lock()
                            if value != nil { successes += 1 }
                            lock.unlock()
                            complete.leave()
                        }
                    }
                })
                precondition(complete.wait(timeout: .now() + 20) == .success)
                precondition(successes == chat.count)
            })
        }
    }
    print("chat20 distinct=20 linesPerBlock=100")
    print("  native \(statistics(nativeChat))")
    if !localOnly {
        print("  service \(statistics(serviceChat))")
        print("  submit \(statistics(submitChat))")
    }
}

func fuzz() {
    guard !localOnly else { return }
    guard remote(CodeFixture.typical(language: "swift", lines: 52)) != nil else {
        print("fuzz unavailable: service preflight failed")
        exit(3)
    }
    var succeeded = 0, rejected = 0
    var maximum: Double = 0
    let fixtures = CodeFixture.fuzz
    for fixture in fixtures {
        var result: [CodeHighlightSpan]?
        let duration = elapsed { result = remote(fixture) }
        maximum = max(maximum, duration)
        if let result = result {
            succeeded += 1
            let packet = CodeHighlightLimits.encode(result)
            precondition(CodeHighlightLimits.decode(packet, code: fixture.text) != nil)
        } else {
            rejected += 1
        }
    }
    let healthy = remote(CodeFixture.typical(language: "swift", lines: 52)) != nil
    print(String(format: "fuzz cases=%d succeeded=%d rejected=%d maximum=%.3fms healthyAfter=%@", fixtures.count, succeeded, rejected, maximum, String(healthy)))
}

DispatchQueue.global(qos: .userInitiated).async {
    if cacheIdle {
        cacheIdleBenchmark()
    } else {
        if !fuzzOnly { benchmark() }
        fuzz()
    }
    withExtendedLifetime((service, listener)) { exit(0) }
}
dispatchMain()
