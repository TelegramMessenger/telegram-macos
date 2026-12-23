import AudioDecodeCore
import AudioDecodeXPC
import CodeHighlightXPC
import Foundation
import IsolatedServiceChecks
import IsolatedServiceProbes
import IsolatedXPC
import LiveCaptions
import LoomAssetClient
import LoomAssetHelper
import LoomAssetWire
import LoomCompilerXPC
import LoomCore
import LottieRenderCore
import LottieRenderXPC
import ModelPreviewCore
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

func assets() {
    IsolatedLoomAssets.install()
    let client = LoomAssetClient.shared, object = Data("{\"a\": [1, 2, 3]}".utf8)
    func onThread<T>(_ body: @escaping () -> T) -> T? {
        let answers = Answers<T>()
        DispatchQueue.global(qos: .userInitiated).async { answers.add(body()) }
        return answers.wait(1, seconds: 30).first
    }
    func value(_ data: Data) -> Result<LoomAssetValue, LoomAssetClient.Failure> {
        onThread { Result { try client.value(data, operation: .json) }.mapError { $0 as? LoomAssetClient.Failure ?? .unavailable } } ?? .failure(.unavailable)
    }
    check(value(object) == .success(.record(["a": .list([.int(1), .int(2), .int(3)])])), "LoomAssetService: reads an object")
    check(value(Data("{".utf8)) == .failure(.malformed), "LoomAssetService: refuses malformed JSON")
    let junk = onThread { Result { try client.files(Data(repeating: 0x50, count: 1 << 20), operation: .archive) }.mapError { $0 as? LoomAssetClient.Failure ?? .unavailable } }
    check(junk == .failure(.malformed), "LoomAssetService: refuses a megabyte that is not an archive")
    let seconds = onThread { () -> Double in
        let started = Date()
        for _ in 0 ..< 200 { _ = try? client.value(object, operation: .json) }
        return Date().timeIntervalSince(started)
    }
    print(String(format: "     LoomAssetService: %.3f ms per small object", (seconds ?? 0) * 5))
    let slots = IsolatedHelper.loomAssets.maximumConcurrentRequests, first = Answers<Bool>(), next = Answers<Bool>()
    func start(_ answers: Answers<Bool>) {
        DispatchQueue.global().async { answers.add((try? client.value(object, operation: .json)) != nil) }
        Thread.sleep(forTimeInterval: 0.05)
    }
    killMidRequest("LoomAssetService", warmUp: { (try? value(object).get()) != nil }, first: { for _ in 0 ..< slots { start(first) } }, next: { start(next) },
                   results: { (first.wait(slots), next.wait(1)) })
}

func signer(_ folder: URL) {
    func file(_ name: String) -> Data { (try? Data(contentsOf: folder.appendingPathComponent(name))) ?? Data() }
    let service = Platform.current.isolatedService(.cmsVerifier), signature = file("signature.cms"), digest = file("digest"), certificate = file("cert.der")
    guard let good = LoomCMSRequest(signature: signature, digest: digest, certificate: certificate),
          let otherDigest = LoomCMSRequest(signature: signature, digest: Data(count: 32), certificate: certificate),
          let otherSigner = LoomCMSRequest(signature: signature, digest: digest, certificate: Data(certificate.reversed())),
          let truncated = LoomCMSRequest(signature: signature.dropLast(9), digest: digest, certificate: certificate) else { return check(false, "LoomCMSVerifier: the fixtures") }
    if #available(macOS 13.0, *) {
        for (identifier, isRight) in [(Bundle.main.bundleIdentifier! + ".LoomCMSVerifier", true), ("org.telegram.lab.other", false)] {
            let pinned = IsolatedTransport(helper: .cmsVerifier, backend: XPCIsolatedBackend { name in
                let connection = XPCIsolatedBackend.embeddedService(name)
                connection?.setCodeSigningRequirement("identifier \"\(identifier)\"")
                return connection
            })
            check((pinned.signerRecord(good) != nil) == isRight, "LoomCMSVerifier: \(isRight ? "accepts its own" : "refuses another") code signature")
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
    check(service.signerRecord(good)?.signedAttributes?.range(of: Data([0x04, 0x20])) != nil, "LoomCMSVerifier: returns the signer of a good signature")
    for (name, request) in [("another digest", otherDigest), ("another certificate", otherSigner), ("a truncated signature", truncated)] {
        let answers = Answers<Outcome>()
        service.submit(.cmsVerify, payload: request.encoded, timeout: 3, completion: answers.add)
        check(answers.wait(1).first == .failure(.rejected(.unsupportedInput)), "LoomCMSVerifier: refuses \(name)")
    }
    let first = Answers<Bool>(), next = Answers<Bool>()
    func start(_ answers: Answers<Bool>) {
        DispatchQueue.global().async { answers.add(service.signerRecord(good) != nil) }
        Thread.sleep(forTimeInterval: 0.05)
    }
    killMidRequest("LoomCMSVerifier", warmUp: { service.signerRecord(good) != nil }, first: { start(first) }, next: { start(next) }, results: { (first.wait(1), next.wait(1)) })
}

func models() {
    let remote = ModelPreviewRemote(), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    typealias Model = Result<Data, ModelPreviewRemoteError>
    func start(_ text: String, _ format: String, _ trust: ModelPreviewTrust = .standard, _ answers: Answers<Model>) {
        let file = folder.appendingPathComponent(UUID().uuidString)
        try? Data((text + "\n# " + file.lastPathComponent + "\n").utf8).write(to: file)
        remote.importModel(path: file.path, fileExtension: format, trust: trust) { result, release in
            answers.add(result)
            release()
        }
    }
    func model(_ text: String, _ format: String = "obj", _ trust: ModelPreviewTrust = .standard) -> Model? {
        let answers = Answers<Model>()
        start(text, format, trust, answers)
        return answers.wait(1, seconds: 40).first
    }
    func vertices(_ result: Model?, _ limits: ModelPreviewLimits = .standard) -> Int {
        guard case let .success(data)? = result, let payload = try? ModelPreviewPayload.decode(data, limits: limits) else { return 0 }
        return payload.meshes.reduce(0) { $0 + $1.positions.count / 3 }
    }
    func grid(_ side: Int) -> String {
        let points = (0 ... side).flatMap { y in (0 ... side).map { x in "v \(x) \(y) \((x * y) % 7)" } }
        let faces = (0 ..< side).flatMap { y in (0 ..< side).map { x -> String in
            let corner = y * (side + 1) + x + 1
            return "f \(corner) \(corner + 1) \(corner + side + 2) \(corner + side + 1)"
        } }
        return (points + faces).joined(separator: "\n")
    }
    let triangle = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3"
    check(remote.isAvailable, "ModelPreviewService: is embedded")
    for trust in ModelPreviewTrust.allCases { check(vertices(model(triangle, "obj", trust), trust.limits) == 3, "ModelPreviewService: imports a triangle (\(trust))") }
    let started = Date(), large = model(grid(400))
    let bytes = (try? large?.get().count) ?? 0
    check(vertices(large) >= 401 * 401 && bytes > 1 << 20, String(format: "ModelPreviewService: %d bytes of a large model arrive in %.0f ms", bytes, Date().timeIntervalSince(started) * 1000))
    for (name, format) in [("obj", "obj"), ("usdz", "usdz"), ("glb", "glb")] {
        guard case .failure(.service)? = model("not a model", format) else { check(false, "ModelPreviewService: refuses a malformed \(name)"); continue }
        check(true, "ModelPreviewService: refuses a malformed \(name)")
    }
    let first = Answers<Model>(), next = Answers<Model>()
    killMidRequest("ModelPreviewService", warmUp: { vertices(model(triangle)) == 3 }, first: { start(triangle, "obj", .standard, first) },
                   next: { start(triangle, "obj", .standard, next) },
                   results: { (first.wait(1).map { vertices($0) == 3 }, next.wait(1, seconds: 40).map { vertices($0) == 3 }) })
}

func captions(_ speech: URL) {
    guard let resources = Bundle.main.resourceURL, let client = LiveCaptionsClient.embedded(), let sound = try? Data(contentsOf: speech),
          let mark = sound.range(of: Data("data".utf8)) else { return check(false, "LiveCaptionsService: is embedded and has speech") }
    let recognizer = resources.appendingPathComponent("en-ru-uk.tzf"), voiceDetector = resources.appendingPathComponent("silero_vad.onnx")
    let samples = sound.dropFirst(mark.upperBound - sound.startIndex + 4)
    let pcm = stride(from: samples.startIndex, to: samples.endIndex - 3, by: 4).map { at in
        Float(bitPattern: (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(samples[at + $1]) << UInt32($1 * 8) })
    } + [Float](repeating: 0, count: 32_000)
    func load(_ client: LiveCaptionsClient, _ recognizer: URL) -> Result<[String], LiveCaptionsClientError>? {
        let answers = Answers<Result<[String], LiveCaptionsClientError>>()
        client.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: 4, completion: answers.add)
        return answers.wait(1, seconds: 60).first
    }
    func words(_ events: [CaptionEvent]) -> String {
        var text = ""
        for case let .commit(words) in events { CaptionText.append(words, to: &text) }
        return text.lowercased()
    }
    func batch(_ index: Int) -> [Float] { Array(pcm[min(index * 1600, pcm.count) ..< min((index + 1) * 1600, pcm.count)]) }
    func transcript(_ stream: LiveCaptionsOrderedStream) -> (text: String, slowest: Double) {
        var events: [CaptionEvent] = [], slowest = 0.0
        for index in 0 ..< pcm.count / 1600 {
            let answers = Answers<[CaptionEvent]?>(), started = Date()
            stream.decode(batch(index), completion: answers.add)
            events += (answers.wait(1).first ?? nil) ?? []
            slowest = max(slowest, Date().timeIntervalSince(started) * 1000)
        }
        let answers = Answers<[CaptionEvent]?>()
        stream.finish(answers.add)
        return (words(events + ((answers.wait(1).first ?? nil) ?? [])), slowest)
    }
    let started = Date()
    check((try? load(client, recognizer)?.get()) == ["en", "ru", "uk"], String(format: "LiveCaptionsService: loads a model in %.0f ms", Date().timeIntervalSince(started) * 1000))
    let broken = LiveCaptionsClient.embedded()
    if case .failure(.loadFailed)? = broken.flatMap({ load($0, voiceDetector) }) { check(true, "LiveCaptionsService: refuses a file that is not a recognizer") }
    else { check(false, "LiveCaptionsService: refuses a file that is not a recognizer") }
    broken?.invalidate()
    let states = Answers<LiveCaptionsOrderedState>(), stream = client.openOrderedStream(languages: ["en"], state: states.add)
    check(states.wait(1) == [.ready], "LiveCaptionsService: opens a stream")
    let (text, slowest) = transcript(stream)
    check(text.contains("weather"), String(format: "LiveCaptionsService: hears \"%@\", slowest 100 ms part %.1f ms", text, slowest))
    let reopened = Answers<LiveCaptionsOrderedState>(), first = Answers<Bool>(), next = Answers<Bool>()
    let crashing = client.openOrderedStream(languages: ["en"], state: reopened.add)
    killMidRequest("LiveCaptionsService", warmUp: { reopened.wait(1) == [.ready] }, first: { crashing.decode(batch(0)) { first.add($0 != nil) } }, next: {
        DispatchQueue.global().async { next.add(reopened.wait(3, seconds: 40) == [.ready, .suspended, .reconnected] && transcript(crashing).text == text) }
    }, results: { (first.wait(1), next.wait(1, seconds: 60)) })
    client.invalidate()
}

func lottie() {
    let name = "LottieRenderService", side: Int32 = 128
    guard let url = Bundle.main.url(forResource: "menu_bookmark", withExtension: "tgs"), let data = try? Data(contentsOf: url) else { return check(false, "\(name): the animation is bundled") }
    let pool = LottieRenderPool.install { print("     " + $0) }
    func pixels(_ renderer: LottieRemoteRenderer, _ frame: Int32) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: Int(side * side * 4))
        return renderer.renderFrameWaiting(with: frame, pixels: &pixels, width: side, height: side, bytesPerRow: side * 4, timeout: 10) ? pixels : nil
    }
    let client = LottieIsolatedClient(), opened = Answers<LottieIsolatedAnimation?>(), drawn = Answers<Bool>(), first = Answers<Bool>(), lost = Answers<Bool>(), next = Answers<Bool>()
    let batch = LottieFrameBatch(frame: 0, count: 1, step: 1, width: side, height: side, bytesPerRow: side * 4)!
    var renderer: LottieRemoteRenderer?, before: [[UInt8]?] = []
    let ready = Answers<Bool>()
    DispatchQueue.global().async {
        renderer = pool.makeRenderer(data: data)
        before = renderer.map { renderer in (0 ..< 12).map { pixels(renderer, $0) } } ?? []
        ready.add(true)
    }
    check(ready.wait(1) == [true] && before.count == 12 && before.allSatisfy { $0?.contains { $0 != 0 } == true }, "\(name): draws 12 frames of a real animation")
    guard let renderer else { return }
    client.open(data) { opened.add(try? $0.get()) }
    guard let animation = opened.wait(1).first ?? nil else { return check(false, "\(name): opens an animation") }
    killMidRequest(name, warmUp: {
        client.render(animation, batch) { drawn.add((try? $0.get()) != nil) }
        return drawn.wait(1) == [true]
    }, first: {
        client.render(animation, batch) {
            first.add((try? $0.get()) != nil)
            lost.add(true)
        }
    }, next: {
        DispatchQueue.global().async {
            _ = lost.wait(1)
            next.add((0 ..< 12).map { pixels(renderer, $0) } == before)
        }
    }, results: { (first.wait(1), next.wait(1, seconds: 30)) })
    client.render(animation, batch) { drawn.add((try? $0.get()) != nil) }
    client.open(data) { opened.add(try? $0.get()) }
    check(drawn.wait(2) == [true, false] && opened.wait(2).last.flatMap { $0 } != nil, "\(name): the old handle is stale and the animation opens again")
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
    let backend = XPCIsolatedBackend(), checks = IsolatedBackendChecks(backend, blamesCrashes: true)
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
assets()
models()
captions(URL(fileURLWithPath: CommandLine.arguments[3]).appendingPathComponent("speech.wav"))
lottie()
signer(URL(fileURLWithPath: CommandLine.arguments[3]))
backend()
print(failed == 0 ? "RESULT PASS" : "RESULT FAIL \(failed)")
exit(failed == 0 ? 0 : 1)
