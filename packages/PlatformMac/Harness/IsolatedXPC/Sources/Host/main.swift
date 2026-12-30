import AudioDecodeCore
import AudioDecodeXPC
import CodeHighlightXPC
import CoreMedia
import CoreText
import DocumentXPC
import Foundation
import ImageDecodeXPC
import ImageIO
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
import MacPixels
import MediaDecodeXPC
import ModelPreviewCore
import PlatformMac
import WidgetEngineXPC
import WidgetRenderXPC
import WidgetSandbox
import PlatformServices

typealias Outcome = Result<Data, IsolatedServiceError>

var failed = 0

func check(_ isTrue: Bool, _ message: String) {
    print((isTrue ? "PASS " : "FAIL ") + message)
    if !isTrue { failed += 1 }
}

func helperPID(_ name: String) -> pid_t? {
    let found = helperPIDs(name)
    return found.count == 1 ? found[0] : nil
}

func helperPIDs(_ name: String) -> [pid_t] {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-i", "-f", Bundle.main.bundlePath + "/Contents/XPCServices/\(name).xpc/"]
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return [] }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: output, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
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
    func pixels(_ session: LottieFrameSourceSession, _ frame: Int32) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: Int(side * side * 4))
        return session.render(frame: frame, pixels: &pixels, width: side, height: side, bytesPerRow: side * 4, timeout: 10) ? pixels : nil
    }
    let client = LottieIsolatedClient(), opened = Answers<LottieIsolatedAnimation?>(), drawn = Answers<Bool>(), first = Answers<Bool>(), lost = Answers<Bool>(), next = Answers<Bool>()
    let batch = LottieFrameBatch(frame: 0, count: 1, step: 1, width: side, height: side, bytesPerRow: side * 4)!
    var session: LottieFrameSourceSession?
    var before: [[UInt8]?] = []
    let ready = Answers<Bool>()
    DispatchQueue.global().async {
        session = LottieFrameSourceSession(source: pool.frameSource, descriptor: FrameSourceDescriptor(contentId: "harness/bookmark"), data: data)
        before = session.map { session in (0 ..< 12).map { pixels(session, $0) } } ?? []
        ready.add(true)
    }
    check(ready.wait(1) == [true] && before.count == 12 && before.allSatisfy { $0?.contains { $0 != 0 } == true }, "\(name): draws 12 frames of a real animation")
    guard let session else { return }
    client.open(data) { opened.add(try? $0.get()) }
    guard let animation = opened.wait(1).first ?? nil else { return check(false, "\(name): opens an animation") }
    killMidRequest(name, warmUp: {
        client.renderBytes(animation, batch) { drawn.add((try? $0.get()) != nil) }
        return drawn.wait(1) == [true]
    }, first: {
        client.renderBytes(animation, batch) {
            first.add((try? $0.get()) != nil)
            lost.add(true)
        }
    }, next: {
        DispatchQueue.global().async {
            _ = lost.wait(1)
            next.add((0 ..< 12).map { pixels(session, $0) } == before)
        }
    }, results: { (first.wait(1), next.wait(1, seconds: 30)) })
    client.renderBytes(animation, batch) { drawn.add((try? $0.get()) != nil) }
    client.open(data) { opened.add(try? $0.get()) }
    check(drawn.wait(2) == [true, false] && opened.wait(2).last.flatMap { $0 } != nil, "\(name): the old handle is stale and the animation opens again")
}

func picture(_ type: String, side: Int, red: CGFloat, frames: Int = 1) -> Data {
    let data = NSMutableData(), destination = CGImageDestinationCreateWithData(data, type as CFString, frames, nil)!
    for index in 0 ..< frames {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: CGFloat(index), blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    }
    CGImageDestinationFinalize(destination)
    return data as Data
}

func images() {
    let name = "ImageDecodeService", client = ImageDecodeClient(cachesResults: false), service = Platform.current.isolatedService(.imageDecode)
    ImageDecodeClient.defaultLog = { print("     " + $0) }
    func decode(_ data: Data, _ options: ImageDecodeOptions = ImageDecodeOptions(maxPixelSize: 1024), using client: ImageDecodeClient) -> ImageDecodeResult? {
        let answers = Answers<ImageDecodeResult?>()
        client.decode(data, options: options, completion: answers.add)
        return answers.wait(1).first ?? nil
    }
    func color(_ image: CGImage?) -> [UInt8]? { (image?.dataProvider?.data as Data?)?.prefix(4).map { $0 } }
    for (type, side) in [("public.png", 64), ("public.jpeg", 900), ("public.tiff", 300)] {
        let image = decode(picture(type, side: side, red: 1), using: client)?.image, pixel = color(image) ?? []
        check(image?.width == side && pixel.count == 4 && pixel[2] > 250 && pixel[0] < 5 && pixel[3] == 255, "\(name): \(type) comes back as pixels \(image?.width ?? 0) \(pixel)")
    }
    var frames = Set<[UInt8]>()
    let gif = picture("com.compuserve.gif", side: 32, red: 0, frames: 2), player = client.uncached()
    for index in 0 ..< 2 {
        var options = ImageDecodeOptions(maxPixelSize: 32, frameIndex: index)
        options.gifSession = true
        if let pixel = color(decode(gif, options, using: player)?.image) { frames.insert(pixel) }
    }
    check(frames.count == 2, "\(name): a GIF session plays its frames")
    check(decode(Data("not a picture".utf8), using: client)?.image == nil, "\(name): malformed input is refused")
    let png = picture("public.png", side: 64, red: 1), request = ImageDecodeRequest(png, options: ImageDecodeOptions(maxPixelSize: 64)).message
    let first = Answers<Bool>(), next = Answers<Bool>(), busy = ImageDecodeLimits.workerCount
    killMidRequest(name, warmUp: { decode(png, using: client)?.image != nil }, first: {
        for _ in 0 ..< busy { service.submit(ImageDecodeOperation.decode.id, message: request, timeout: 10, priority: .user) { first.add((try? $0.get()) != nil) } }
    }, next: {
        service.submit(ImageDecodeOperation.decode.id, message: request, timeout: 10, priority: .user) { next.add((try? $0.get()) != nil) }
    }, results: { (first.wait(busy), next.wait(1)) })
    guard let old = helperPID(name) else { return check(false, "\(name): one helper process") }
    let answers = Answers<Bool>()
    kill(old, SIGSTOP)
    client.decode(png) { answers.add($0?.image?.width == 64) }
    Thread.sleep(forTimeInterval: 0.2)
    kill(old, SIGKILL)
    check(answers.wait(1) == [true] && !client.isPayloadPoisoned(png), "\(name): a picture whose helper was killed is decoded once more and not blamed")
}

final class MediaBytes: MediaDecodeInputSource {
    let data: Data
    private let gate = NSCondition()
    private var held: [() -> Void] = [], isHolding = false

    init(_ data: Data) { self.data = data }

    var waiting: Int { gate.withLock { held.count } }
    func hold() { gate.withLock { isHolding = true } }

    func release() {
        gate.withLock { () -> [() -> Void] in
            defer { (held, isHolding) = ([], false) }
            return held
        }.forEach { $0() }
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        let answer = { reply(self.data.dropFirst(Int(offset)).prefix(Int(count))) }
        if gate.withLock({ () -> Bool in if isHolding { held.append(answer) }; return isHolding }) { return }
        answer()
    }
}

func media() {
    MediaDecodeClient.log = { print("     " + $0) }
    let name = "MediaDecodeService", standby = "MediaDecodeStandbyService", client = MediaDecodeClient { Platform.current.isolatedService(.mediaDecode) }
    func resource(_ name: String) -> URL { Bundle.main.resourceURL!.appendingPathComponent(name) }
    func bytes(_ name: String) -> Data { (try? Data(contentsOf: resource(name))) ?? Data() }
    func value<T>(seconds: TimeInterval = 15, _ body: (@escaping (T) -> Void) -> Void) -> T? {
        let answers = Answers<T>()
        body(answers.add)
        return answers.wait(1, seconds: seconds).first
    }
    func open(_ input: MediaBytes, _ identity: String, audio: Bool = false, hardware: Bool = true, using client: MediaDecodeClient) -> MediaDecodeStream? {
        try? value { client.open(input: input, size: Int64(input.data.count), identity: identity, audio: audio, hardware: hardware, completion: $0) }?.get()
    }
    func next(_ stream: MediaDecodeStream) -> (start: Double, end: Double)? {
        switch value({ stream.read(completion: $0) }) as Result<MediaDecodeOutput?, MediaDecodeError>? {
        case let .success(.video(frame)?): return (frame.pts.seconds, (frame.pts + frame.duration).seconds)
        case let .success(.audio(frame)?): return (frame.pts.seconds, (frame.pts + frame.duration).seconds)
        default: return nil
        }
    }
    func rest(_ stream: MediaDecodeStream) -> [Double] {
        var starts: [Double] = []
        while let frame = next(stream) { starts.append(frame.start) }
        return starts
    }
    func continues(_ starts: [Double]) -> Bool { zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 > 0 && $1 - $0 < 0.11 } }

    check(value { client.prewarm(completion: $0) } == true, "\(name): warms up")
    for file in ["h264.mp4", "hevc.mp4", "av1.mp4"] {
        for hardware in [true, false] {
            let stream = open(MediaBytes(bytes(file)), file, hardware: hardware, using: client), starts = stream.map(rest) ?? []
            check(starts.count >= 30 && continues(starts), "\(name): \(file) plays \(starts.count) frames, hardware \(hardware)")
            check(value { stream?.seek(to: MediaTime(value: 1, timescale: 1), completion: $0) } == true && stream.flatMap(next)?.end ?? 0 > 1, "\(name): \(file) seeks")
            stream?.close()
        }
        let picture: Result<MediaDecodeFirstFrame, MediaDecodeError>? = value { client.firstFrame(input: MediaBytes(bytes(file)), size: Int64(bytes(file).count), identity: file, maximumSize: CGSize(width: 320, height: 320), completion: $0) }
        check((try? picture?.get())?.image.width == 128, "\(name): \(file) has a first frame")
        let timing: Result<MediaDecodeTiming, MediaDecodeError>? = value { client.timing(path: resource(file).path, completion: $0) }
        check((try? timing?.get())?.video?.duration ?? 0 > 2.9, "\(name): \(file) has timing")
        let metadata: Result<MediaDecodeMetadata, MediaDecodeError>? = value { client.metadata(path: resource(file).path, completion: $0) }
        check((try? metadata?.get())?.hasVideo == true, "\(name): \(file) has metadata")
    }
    let song = open(MediaBytes(bytes("artist-only.m4a")), "song", audio: true, using: client), packets = song.map(rest) ?? []
    check(!packets.isEmpty && continues(packets), "\(name): sound plays \(packets.count) packets")
    song?.close()
    let broken: Result<MediaDecodeStream, MediaDecodeError>? = value { client.open(input: MediaBytes(Data(repeating: 0xff, count: 9000)), size: 9000, identity: "broken", audio: false, completion: $0) }
    check((try? broken?.get()) == nil && broken != nil, "\(name): malformed input is refused")

    let film = bytes("h264.mp4"), slow = (0 ..< 40).map { _ in MediaBytes(film) }, opened = Answers<Bool>()
    slow.enumerated().forEach { index, input in
        input.hold()
        client.open(input: input, size: Int64(film.count), identity: "slow \(index)", audio: false) { result in opened.add((try? result.get()).map { $0.close() } != nil) }
    }
    while slow.contains(where: { $0.waiting == 0 }) { Thread.sleep(forTimeInterval: 0.01) }
    Thread.sleep(forTimeInterval: 9)
    let started = Date(), quick = open(MediaBytes(film), "quick", using: client)
    check(quick != nil, "\(name): 40 stalled downloads for 9 s leave room for the next video, \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    quick?.close()
    slow.forEach { $0.release() }
    check(opened.wait(40) == Array(repeating: true, count: 40), "\(name): the stalled videos open once their bytes arrive")

    let survivor = open(MediaBytes(film), "survivor", using: client), first = Answers<Bool>(), after = Answers<Bool>(), limit = CGSize(width: 64, height: 64)
    var starts = (0 ..< 5).compactMap { _ in survivor.flatMap(next)?.start }
    killMidRequest(name, warmUp: { starts.count == 5 }, first: {
        client.firstFrame(input: MediaBytes(film), size: Int64(film.count), identity: "killed", maximumSize: limit) { first.add((try? $0.get()) != nil) }
        Thread.sleep(forTimeInterval: 0.05)
    }, next: {}, results: {
        let failed = first.wait(1)
        client.firstFrame(input: MediaBytes(film), size: Int64(film.count), identity: "killed", maximumSize: limit) { after.add((try? $0.get()) != nil) }
        return (failed, after.wait(1))
    })
    starts += survivor.map(rest) ?? []
    check(starts.count == 30 && continues(starts), "\(name): a video that was playing continues without a gap, \(starts.count) frames")
    survivor?.close()

    let shared = MediaDecodeClient(standby: { Platform.current.isolatedService(.mediaDecodeStandby) }) { Platform.current.isolatedService(.mediaDecode) }
    check(value { shared.prewarm(completion: $0) } == true, "\(standby): warms up")
    guard let playing = open(MediaBytes(film), "standby", using: shared), let active = helperPIDs(name).last else { return check(false, "\(name): a second connection has its own process") }
    starts = (0 ..< 5).compactMap { _ in next(playing)?.start }
    helperPIDs(name).forEach { kill($0, SIGKILL) }
    let resumed = Date()
    if let frame = next(playing) { starts.append(frame.start) }
    let gap = Date().timeIntervalSince(resumed)
    starts += rest(playing)
    check(starts.count == 30 && continues(starts), "\(standby): takes the video over from \(active) in \(Int(gap * 1000)) ms without a gap")
    playing.close()
}

func pdf(_ side: CGFloat, pages: Int = 1) -> Data {
    let data = NSMutableData()
    var bounds = CGRect(x: 0, y: 0, width: side, height: side)
    let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &bounds, nil)!
    for page in 0 ..< pages {
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side / CGFloat(page + 1)))
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

func written(_ text: String) -> CGImage {
    let context = CGContext(data: nil, width: 900, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 900, height: 300))
    let font = CTFontCreateWithName("Helvetica" as CFString, 96, nil)
    context.textPosition = CGPoint(x: 60, y: 110)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
    return context.makeImage()!
}

func documents() {
    DocumentClient.log = { print("     " + $0) }
    func answer<Value>(seconds: TimeInterval = 15, _ start: (@escaping (Value?) -> Void) -> Void) -> Value? {
        let answers = Answers<Value?>()
        start(answers.add)
        return answers.wait(1, seconds: seconds).first ?? nil
    }
    let shared = DocumentClient.shared, fast = DocumentClient.fast
    let received = answer { _ = shared.renderReceivedPDFPreview(data: pdf(200), completion: $0) } as DocumentPDFPage?
    check(received?.imageSize == CGSize(width: 200, height: 200), "DocumentService: a received PDF is drawn (\(received?.raster.width ?? 0) px)")
    let pages = answer { _ = shared.renderPDFNatural(data: pdf(300, pages: 3), page: 2, completion: $0) } as DocumentPDFPage?
    check(pages?.pageCount == 3 && pages?.raster.width ?? 0 >= 300, "DocumentService: page 3 of 3 is drawn")
    let large = answer { _ = shared.renderPDFNatural(data: pdf(4200), includeText: false, completion: $0) } as DocumentPDFPage?
    let largeBytes = (large?.raster.width ?? 0) * (large?.raster.height ?? 0) * 4
    check(largeBytes > 64 << 20, "DocumentService: a page of \(largeBytes >> 20) MB comes back")
    check((answer { _ = shared.renderReceivedPDFPreview(data: Data("%PDF-broken".utf8), completion: $0) } as DocumentPDFPage?) == nil, "DocumentService: a broken PDF is refused")
    let rtf = Data("{\\rtf1\\ansi hello \\b world}".utf8)
    check((answer { _ = fast.importSanitizedText(data: rtf, format: .rtf, completion: $0) } as DocumentAttributedText?)?.text == "hello world", "DocumentFastService: rich text is imported")
    check((answer { _ = fast.importSanitizedText(data: Data("<p>web <b>page</b></p>".utf8), format: .html, completion: $0) } as DocumentAttributedText?)?.text.contains("web page") == true, "DocumentFastService: HTML is imported")
    let markdown = Data(("**bold** " + String(repeating: "text ", count: 60_000)).utf8)
    check((answer { _ = fast.importInlineMarkdown(data: markdown, completion: $0) } as DocumentInlineMarkdown?)?.text.hasPrefix("bold text") == true, "DocumentFastService: \(markdown.count >> 10) KB of Markdown is formatted")
    let sign = PlatformImage(written("TELEGRAM 2026")), progress = Answers<Double>()
    let started = Date()
    let words = answer(seconds: 110) { _ = shared.recognize(image: sign, mode: .text, progress: progress.add, completion: $0) } as [DocumentRecognition]?
    check(words?.contains { $0.text.contains("2026") } == true, "DocumentRecognitionService: text is recognized \(words?.map(\.text) ?? []) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s, cold")
    let fractions = progress.wait(0)
    check(fractions.allSatisfy { (0 ... 1).contains($0) }, "DocumentRecognitionService: \(fractions.count) progress updates")
    let lifted = Answers<Bool>(), read = Answers<Bool>()
    _ = shared.liftSubject(image: sign, point: nil) { _ in lifted.add(true) }
    _ = shared.recognize(image: sign, mode: .textAndQR) { read.add($0 != nil) }
    check(lifted.wait(1, seconds: 40) == [true] && read.wait(1, seconds: 40) == [true], "DocumentRecognitionService: lifting and recognition both finish")

    func text(_ client: DocumentClient, _ value: String, _ answers: Answers<Bool>) { client.importSanitizedText(data: Data("{\\rtf1 \(value)}".utf8), format: .rtf) { answers.add($0?.text == value) } }
    for (name, client) in [("DocumentService", shared), ("DocumentFastService", fast)] {
        let warm = Answers<Bool>(), first = Answers<Bool>(), next = Answers<Bool>(), again = Answers<Bool>()
        killMidRequest(name, warmUp: { text(client, "warm", warm); return warm.wait(1) == [true] }, first: { text(client, "killed", first) }, next: { text(client, "next", next) },
                       results: { (first.wait(1), next.wait(1)) })
        text(client, "killed", again)
        check(again.wait(1) == [true], "\(name): the document that was running is not blamed for the kill")
    }
    let first = Answers<Bool>(), next = Answers<Bool>()
    killMidRequest("DocumentRecognitionService", warmUp: { true }, first: { shared.recognize(image: sign, mode: .text) { first.add($0 != nil) } },
                   next: { shared.recognize(image: sign, mode: .text) { next.add($0 != nil) } }, results: { (first.wait(1), next.wait(1, seconds: 110)) })
}

func widgets() {
    func pump(_ seconds: TimeInterval = 20, until isDone: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !isDone() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        return isDone()
    }
    func open(_ html: String) -> WidgetHost? {
        var options = WidgetHost.Options()
        options.asyncValidation = true
        return try? WidgetHost(html: html, theme: "light", width: 320, options: options, rendererFactory: { _, theme, width in RemoteWidgetRenderer(theme: theme, width: width)! })
    }
    let page = "<div id='d'>a</div><script>var d=document.getElementById('d');d.style.height='50px';console.log('height:'+d.offsetHeight);</script>"
    func isShown(_ host: WidgetHost?) -> Bool { host?.diagnostics.loaded == true && host?.diagnostics.rendered == true && host?.diagnostics.dead == nil }
    WidgetEngineXPC.install()

    let first = [open(page), open(page)]
    check(pump { first.allSatisfy(isShown) }, "WidgetService: two widgets are laid out and drawn \(first.map { $0?.diagnostics.dead ?? "alive" })")
    check(first.allSatisfy { $0?.diagnostics.logs.contains { $0.text == "height:50" } == true }, "WidgetService: a script reads the layout of the renderer")
    let old = helperPID("WidgetService")
    check(old != nil, "WidgetService: every widget runs in one helper process")

    let runaway = open("<p>x</p><script>for(;;){try{}catch(e){}}</script>")
    check(pump { runaway?.diagnostics.dead != nil } && runaway?.diagnostics.dead?.contains("CPU") == true, "WidgetService: a runaway script is stopped (\(runaway?.diagnostics.dead ?? "alive"))")
    check(first.allSatisfy(isShown) && helperPID("WidgetService") == old, "WidgetService: the other widgets keep running")

    var refused: String??
    WidgetPayloadDecoder.shared.decode(Data([0x1f, 0x8b, 8, 0, 1, 2, 3])) { html in DispatchQueue.main.async { refused = .some(html) } }
    check(pump { refused != nil } && refused == .some(nil), "WidgetService: a damaged payload is refused")

    var deaths = [0, 0]
    for (index, host) in first.enumerated() { (host?.rendererObject as? RemoteWidgetRenderer)?.onDied = { _ in deaths[index] += 1 } }
    guard let old else { return }
    kill(old, SIGSTOP)
    first.forEach { $0?.setTheme("dark") }
    kill(old, SIGKILL)
    check(pump { first.allSatisfy { $0?.diagnostics.dead != nil } && !deaths.contains(0) }, "WidgetService: a killed helper ends each widget \(first.map { $0?.diagnostics.dead ?? "alive" })")
    let next = open(page)
    check(pump { isShown(next) }, "WidgetService: the next widget is drawn (\(next?.diagnostics.dead ?? "alive"))")
    check(deaths == [1, 1], "WidgetService: each widget failed once \(deaths)")
    let new = helperPID("WidgetService")
    check(new != nil && new != old, "WidgetService: it ran in a new process \(old) -> \(new ?? 0)")
    (first + [runaway, next]).forEach { $0?.destroy() }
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
DispatchQueue.global().asyncAfter(deadline: .now() + 480) {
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
images()
media()
documents()
widgets()
signer(URL(fileURLWithPath: CommandLine.arguments[3]))
backend()
print(failed == 0 ? "RESULT PASS" : "RESULT FAIL \(failed)")
exit(failed == 0 ? 0 : 1)
