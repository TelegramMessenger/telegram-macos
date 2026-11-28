import XCTest
@testable import HarnessCore

private final class FakeTinyAsr: @unchecked Sendable {
    let fd: Int32
    private var carry = Data()
    private let lock = NSLock()
    private var requestValue: String?
    private var samplesValue = 0
    private var endedValue = false
    let done = DispatchSemaphore(value: 0)

    var request: String? { lock.withLock { requestValue } }
    var samples: Int { lock.withLock { samplesValue } }
    var ended: Bool { lock.withLock { endedValue } }

    init(fd: Int32, script: @escaping @Sendable (FakeTinyAsr) -> Void) {
        self.fd = fd
        Thread.detachNewThread { [self] in
            script(self)
            close(fd)
            done.signal()
        }
    }

    private func fill() -> Bool {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count > 0 else { return false }
        carry.append(contentsOf: buffer[0 ..< count])
        return true
    }

    @discardableResult
    func readRequest() -> String? {
        while true {
            if let index = carry.firstIndex(of: 10) {
                let line = String(decoding: carry[carry.startIndex ..< index], as: UTF8.self)
                carry.removeSubrange(carry.startIndex ... index)
                lock.withLock { requestValue = line }
                return line
            }
            guard fill() else { return nil }
        }
    }

    @discardableResult
    func readAudio() -> Bool {
        while true {
            while carry.count >= 4 {
                let word = carry.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                carry.removeFirst(4)
                if UInt32(littleEndian: word) == TinyAsrWire.endMark {
                    lock.withLock { endedValue = true }
                    return true
                }
                lock.withLock { samplesValue += 1 }
            }
            guard fill() else { return false }
        }
    }

    func send(_ line: String) {
        let data = Data((line + "\n").utf8)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }
}

private final class Updates: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [DictationTranscriptUpdate] = []

    func add(_ update: DictationTranscriptUpdate) {
        lock.withLock { values.append(update) }
    }

    var all: [DictationTranscriptUpdate] { lock.withLock { values } }
}

final class TinyAsrTests: XCTestCase {
    override func setUp() {
        super.setUp()
        signal(SIGPIPE, SIG_IGN)
    }

    private func pair() -> (Int32, Int32) {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        return (fds[0], fds[1])
    }

    private func option(_ locale: String, _ kind: DictationEngineKind = .speechTranscriber, _ readiness: DictationEngineReadiness = .ready) -> DictationEngineOption {
        DictationEngineOption(kind: kind, locale: locale, readiness: readiness)
    }

    func testTheWireFormat() {
        XCTAssertEqual(TinyAsrWire.end, Data([0xAD, 0xDE, 0xC0, 0x7F]))
        XCTAssertEqual(TinyAsrWire.request(language: "RU"), Data("{\"op\":\"transcribe\",\"lang\":\"ru\"}\n".utf8))
        for bad in ["", "ru\"}", "toolonglang", "r u", "ру", "en-US"] {
            XCTAssertNil(TinyAsrWire.request(language: bad), bad)
        }
        let audio = TinyAsrWire.audio([0.5, -2, 3, .nan, .infinity, Float(bitPattern: TinyAsrWire.endMark)])
        let expected: [Float] = [0.5, -1, 1, 0, 0, 0]
        XCTAssertEqual(audio.count, expected.count * 4)
        for (index, value) in expected.enumerated() {
            let word = audio.subdata(in: index * 4 ..< index * 4 + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            XCTAssertEqual(Float(bitPattern: UInt32(littleEndian: word)), value, "sample \(index)")
        }
        XCTAssertEqual(TinyAsrWire.audio([]), Data())
    }

    func testInfoAndEventsParse() {
        XCTAssertEqual(TinyAsrInfo.parse("{\"ok\":true,\"commit\":\"0720d4a\",\"models\":[\"en-ru-uk\"],\"langs\":[\"en\",\"ru\",\"uk\"],\"chunk_ms\":320}"), TinyAsrInfo(commit: "0720d4a", models: ["en-ru-uk"], languages: ["en", "ru", "uk"]))
        XCTAssertNil(TinyAsrInfo.parse("{\"ok\":false}"))
        XCTAssertNil(TinyAsrInfo.parse("{\"error\":\"busy\"}"))
        XCTAssertNil(TinyAsrInfo.parse("not json"))
        XCTAssertTrue(TinyAsrInfo(commit: "", models: [], languages: ["ru"]).supports("ru"))
        XCTAssertFalse(TinyAsrInfo(commit: "", models: [], languages: ["ru"]).supports("en"))
        XCTAssertEqual(TinyAsrEvent.parse("{\"committed\":\"привет\",\"volatile\":\"ми\"}"), .update(committed: "привет", volatile: "ми"))
        XCTAssertEqual(TinyAsrEvent.parse("{\"committed\":\"hi\"}\r"), .update(committed: "hi", volatile: ""))
        XCTAssertEqual(TinyAsrEvent.parse("{\"final\":\"привет мир\"}"), .final("привет мир", truncated: false))
        XCTAssertEqual(TinyAsrEvent.parse("{\"final\":\"x\",\"truncated\":true}"), .final("x", truncated: true))
        XCTAssertEqual(TinyAsrEvent.parse("{\"error\":\"busy\"}"), .failure("busy"))
        XCTAssertNil(TinyAsrEvent.parse(""))
        XCTAssertNil(TinyAsrEvent.parse("{\"other\":1}"))
        XCTAssertNil(TinyAsrEvent.parse("[1]"))
    }

    func testAStreamSendsOneLanguageThenAudioAndReturnsTheFinalText() {
        let (client, server) = pair()
        let fake = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.send("{\"committed\":\"привет\",\"volatile\":\"ми\"}")
            fake.readAudio()
            fake.send("{\"final\":\"привет мир\"}")
        }
        let updates = Updates()
        let stream = TinyAsrStream(fd: client) { committed, volatile in
            updates.add(DictationTranscriptUpdate(committed: committed, volatile: volatile))
        }
        stream.start(language: "ru")
        stream.append([Float](repeating: 0.1, count: 3200))
        stream.append([])
        stream.append([Float](repeating: .nan, count: 1600))
        XCTAssertEqual(stream.finish(timeout: 5), .success("привет мир"))
        XCTAssertEqual(fake.done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(fake.request, "{\"op\":\"transcribe\",\"lang\":\"ru\"}")
        XCTAssertEqual(fake.samples, 4800)
        XCTAssertTrue(fake.ended)
        XCTAssertEqual(updates.all, [DictationTranscriptUpdate(committed: "привет", volatile: "ми")])
        XCTAssertEqual(stream.finish(timeout: 1), .success("привет мир"), "a second finish gives the same answer")
    }

    func testAStreamReportsTheServiceErrorAHangUpAndASilentService() {
        let (busyClient, busyServer) = pair()
        _ = FakeTinyAsr(fd: busyServer) { fake in
            fake.readRequest()
            fake.send("{\"error\":\"busy\"}")
            fake.readAudio()
        }
        let busy = TinyAsrStream(fd: busyClient) { _, _ in }
        busy.start(language: "ru")
        XCTAssertEqual(busy.finish(timeout: 5), .failure(HarnessFailure("tinyasr: busy")))

        let (goneClient, goneServer) = pair()
        _ = FakeTinyAsr(fd: goneServer) { fake in
            fake.readRequest()
        }
        let gone = TinyAsrStream(fd: goneClient) { _, _ in }
        gone.start(language: "ru")
        gone.append([Float](repeating: 0, count: 160))
        XCTAssertEqual(gone.finish(timeout: 5), .failure(HarnessFailure(TinyAsrClient.notRunning)))

        let (slowClient, slowServer) = pair()
        let release = DispatchSemaphore(value: 0)
        let slowFake = FakeTinyAsr(fd: slowServer) { fake in
            fake.readRequest()
            fake.readAudio()
            _ = release.wait(timeout: .now() + 10)
        }
        let slow = TinyAsrStream(fd: slowClient) { _, _ in }
        slow.start(language: "ru")
        let started = Date()
        XCTAssertEqual(slow.finish(timeout: 0.3), .failure(HarnessFailure("tinyasr took too long.")))
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        release.signal()
        XCTAssertEqual(slowFake.done.wait(timeout: .now() + 5), .success)

        let (badClient, badServer) = pair()
        let badFake = FakeTinyAsr(fd: badServer) { fake in
            fake.readRequest()
        }
        let bad = TinyAsrStream(fd: badClient) { _, _ in }
        bad.start(language: "not a language")
        XCTAssertEqual(bad.finish(timeout: 2), .failure(HarnessFailure("tinyasr has no model for this language.")))
        XCTAssertEqual(badFake.done.wait(timeout: .now() + 5), .success)
        XCTAssertNil(badFake.request, "nothing is sent for a language the wire can't carry")
    }

    func testAnAnswerCutShortByTheServiceCountsAsAFailure() {
        let (client, server) = pair()
        _ = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.readAudio()
            fake.send("{\"final\":\"the first ten minutes\",\"truncated\":true}")
        }
        let stream = TinyAsrStream(fd: client) { _, _ in }
        stream.start(language: "ru")
        stream.append([Float](repeating: 0.1, count: 1600))
        XCTAssertEqual(stream.finish(timeout: 5), .failure(HarnessFailure(TinyAsrStream.cutShort)))
        XCTAssertEqual(stream.cutText, "the first ten minutes")
        let plan = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: true, tiny: ["ru"])
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.truncated("the first ten minutes")), loudestDBFS: -20, plan: plan, retried: false), .retry(.speechTranscriber), "the Mac's recognizer then hears the whole clip")
    }

    func testWithNoBackupACutShortAnswerIsKeptRatherThanLost() {
        let byHand = DictationEnginePlan.choose(.tinyasr, apple: [option("ru-RU")], whisperEligible: true, tiny: ["ru"])
        XCTAssertNil(byHand.fallback)
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.truncated(" the first ten minutes ")), loudestDBFS: -20, plan: byHand, retried: false), .accept(DictationText.clean(" the first ten minutes ")))
        let alone = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU", .speechTranscriber, .needsDownload)], whisperEligible: false, tiny: ["ru"])
        XCTAssertEqual(alone.primary, .tinyasr)
        XCTAssertNil(alone.fallback)
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.truncated("слова")), loudestDBFS: -20, plan: alone, retried: false), .accept(DictationText.clean("слова")))
        let plan = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: true, tiny: ["ru"])
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.truncated("слова")), loudestDBFS: -20, plan: plan, retried: true), .accept(DictationText.clean("слова")))
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.truncated("  ")), loudestDBFS: -20, plan: byHand, retried: false), .fail(.truncated("  ")))
        XCTAssertEqual(DictationRecognitionError.truncated("x").message, TinyAsrStream.cutShort)
    }

    func testTextFromTheVMIsOnlyEverWords() {
        XCTAssertEqual(TinyAsrText.safe("  привет\n мир\t!  ", limit: 100), "привет мир !")
        XCTAssertEqual(TinyAsrText.safe("rm -rf ~\u{0A}echo\u{1B}[2J \u{202E}evil\u{2028}x\u{7F}", limit: 100), "rm -rf ~ echo [2J evil x")
        XCTAssertEqual(TinyAsrText.safe("می\u{200C}خواهم", limit: 100), "می\u{200C}خواهم")
        XCTAssertEqual(TinyAsrText.safe("a\u{200B}b\u{FEFF}c\u{E000}d", limit: 100), "abcd")
        XCTAssertEqual(TinyAsrText.safe("\r\n\u{0}", limit: 100), "")
        XCTAssertEqual(TinyAsrText.safe(String(repeating: "слово ", count: 500), limit: TinyAsrText.limit(seconds: 2)).count, 280)
        XCTAssertEqual(TinyAsrText.limit(seconds: 0), 200)
        XCTAssertEqual(TinyAsrText.limit(seconds: 60), 2600)
        XCTAssertEqual(TinyAsrText.limit(seconds: -5), 200)
        XCTAssertEqual(TinyAsrText.failure("busy\nnow"), "tinyasr: busy now")
        XCTAssertEqual(TinyAsrText.failure(String(repeating: "x", count: 900)).count, 209)
    }

    func testTheRecognizerCleansWhatTheServiceSends() async throws {
        let (client, server) = pair()
        _ = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.send("{\"committed\":\"при\\u001bвет\\n\",\"volatile\":\"\\u202eмир\"}")
            fake.readAudio()
            fake.send("{\"final\":\"привет\\nмир\\u0007\"}")
        }
        let updates = Updates()
        let recognizer = TinyAsrRecognizer(languages: ["ru"]) { client }
        recognizer.onUpdate = { updates.add($0) }
        try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
        recognizer.begin()
        recognizer.append([Float](repeating: 0.1, count: 1600))
        let text = try await recognizer.finish()
        XCTAssertEqual(text, "привет мир")
        XCTAssertEqual(updates.all.first?.committed, "при вет")
        XCTAssertEqual(updates.all.first?.volatile, "мир")
    }

    func testCancelEndsAWaitingFinish() {
        let (client, server) = pair()
        let release = DispatchSemaphore(value: 0)
        let fake = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.readAudio()
            _ = release.wait(timeout: .now() + 10)
        }
        let stream = TinyAsrStream(fd: client) { _, _ in }
        stream.start(language: "uk")
        let finished = expectation(description: "finish returns")
        DispatchQueue.global().async {
            XCTAssertEqual(stream.finish(timeout: 30), .failure(HarnessFailure(TinyAsrStream.cancelled)))
            finished.fulfill()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            stream.cancel()
        }
        wait(for: [finished], timeout: 5)
        release.signal()
        XCTAssertEqual(fake.done.wait(timeout: .now() + 5), .success)
        stream.append([0.1])
        stream.cancel()
    }

    func testInfoIsReadOverTheSocket() {
        let (client, server) = pair()
        let fake = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.send("{\"ok\":true,\"commit\":\"abc1234\",\"models\":[\"en-ru-uk\"],\"langs\":[\"en\",\"ru\",\"uk\"],\"chunk_ms\":320}")
        }
        XCTAssertEqual(TinyAsrClient.info(timeout: 2) { client }, .success(TinyAsrInfo(commit: "abc1234", models: ["en-ru-uk"], languages: ["en", "ru", "uk"])))
        XCTAssertEqual(fake.done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(fake.request, "{\"op\":\"info\"}")

        XCTAssertEqual(TinyAsrClient.info(timeout: 1) { throw HarnessFailure("no vm") }, .failure(HarnessFailure(TinyAsrClient.notRunning)))

        let (deadClient, deadServer) = pair()
        close(deadServer)
        XCTAssertEqual(TinyAsrClient.info(timeout: 1) { deadClient }, .failure(HarnessFailure(TinyAsrClient.notRunning)))

        let (busyClient, busyServer) = pair()
        _ = FakeTinyAsr(fd: busyServer) { fake in
            fake.readRequest()
            fake.send("{\"error\":\"busy\"}")
        }
        XCTAssertEqual(TinyAsrClient.info(timeout: 2) { busyClient }, .failure(HarnessFailure("tinyasr: busy")))
    }

    func testTheRecognizerSpeaksOneLanguageOfTheLocale() async throws {
        XCTAssertEqual(TinyAsrRecognizer.language(for: Locale(identifier: "ru-RU"), among: ["en", "ru", "uk"]), "ru")
        XCTAssertEqual(TinyAsrRecognizer.language(for: Locale(identifier: "uk"), among: ["en", "ru", "uk"]), "uk")
        XCTAssertNil(TinyAsrRecognizer.language(for: Locale(identifier: "de-DE"), among: ["en", "ru", "uk"]))
        XCTAssertEqual(TinyAsrRecognizer.timeout(seconds: 2), TinyAsrRecognizer.minimumTimeout)
        XCTAssertEqual(TinyAsrRecognizer.timeout(seconds: 30), 15)
        XCTAssertEqual(TinyAsrRecognizer.timeout(seconds: 60), TinyAsrRecognizer.maximumTimeout)
        XCTAssertEqual(TinyAsrRecognizer.timeout(seconds: 900), TinyAsrRecognizer.maximumTimeout, "the words arrive while you speak, so a long clip doesn't need a long wait at the end")

        let none = TinyAsrRecognizer(languages: ["en", "ru", "uk"]) { throw HarnessFailure("unused") }
        do {
            try await none.prepare(locale: Locale(identifier: "de-DE"))
            XCTFail("German has no model")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .unavailable(TinyAsrRecognizer.noModel))
        }

        let (client, server) = pair()
        let fake = FakeTinyAsr(fd: server) { fake in
            fake.readRequest()
            fake.send("{\"committed\":\" привет \",\"volatile\":\"ми\"}")
            fake.readAudio()
            fake.send("{\"final\":\" привет мир \"}")
        }
        let updates = Updates()
        let recognizer = TinyAsrRecognizer(languages: ["en", "ru", "uk"]) { client }
        XCTAssertEqual(recognizer.kind, .tinyasr)
        recognizer.onUpdate = { updates.add($0) }
        try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
        XCTAssertEqual(recognizer.detectedLanguage, "ru")
        recognizer.begin()
        recognizer.append([Float](repeating: 0.2, count: 1600))
        recognizer.append([Float](repeating: 0.2, count: 1600))
        let text = try await recognizer.finish()
        XCTAssertEqual(text, DictationText.clean(" привет мир "))
        XCTAssertEqual(fake.done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(fake.request, "{\"op\":\"transcribe\",\"lang\":\"ru\"}")
        XCTAssertEqual(fake.samples, 3200)
        XCTAssertEqual(updates.all.map(\.language), ["ru"])
        XCTAssertEqual(updates.all.map(\.committed), [DictationText.clean(" привет ")])

        let offline = TinyAsrRecognizer(languages: ["ru"]) { throw HarnessFailure("no vm") }
        try await offline.prepare(locale: Locale(identifier: "ru"))
        offline.begin()
        offline.append([0.1])
        do {
            _ = try await offline.finish()
            XCTFail("nothing to connect to")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .unavailable(TinyAsrClient.notRunning))
        }
        await offline.cancel()
    }

    func testAutomaticUsesTinyasrOnlyWhereItIsBetter() {
        let tiny = ["en", "ru", "uk"]
        let russian = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: true, tiny: tiny)
        XCTAssertEqual(russian.primary, .tinyasr)
        XCTAssertEqual(russian.fallback, .speechTranscriber)
        XCTAssertEqual(russian.locale, "ru-RU")
        XCTAssertEqual(russian.locales, ["ru-RU"])
        let ukrainian = DictationEnginePlan.choose(.automatic, apple: [option("uk-UA", .speechTranscriber, .needsDownload)], whisperEligible: true, tiny: tiny)
        XCTAssertEqual(ukrainian.primary, .tinyasr)
        XCTAssertEqual(ukrainian.fallback, .whisper)
        let alone = DictationEnginePlan.choose(.automatic, apple: [option("uk-UA", .speechTranscriber, .needsDownload)], whisperEligible: false, tiny: tiny)
        XCTAssertEqual(alone.primary, .tinyasr)
        XCTAssertNil(alone.fallback)
        let mixed = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU"), option("en-US")], whisperEligible: false, tiny: tiny)
        XCTAssertEqual(mixed.primary, .tinyasr)
        XCTAssertEqual(mixed.locales, ["ru-RU", "en-US"])
        let english = DictationEnginePlan.choose(.automatic, apple: [option("en-US"), option("ru-RU")], whisperEligible: false, tiny: tiny)
        XCTAssertEqual(english.primary, .speechTranscriber, "Apple stays the default when English comes first")
        let german = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU"), option("de-DE")], whisperEligible: false, tiny: tiny)
        XCTAssertEqual(german.primary, .speechTranscriber, "one language without a model keeps Apple for both")
        let missing = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: false, tiny: nil)
        XCTAssertEqual(missing.primary, .speechTranscriber)
        XCTAssertEqual(missing, DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: false))
        let narrow = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: false, tiny: ["en"])
        XCTAssertEqual(narrow.primary, .speechTranscriber)
    }

    func testChoosingTinyasrByHand() {
        let absent = DictationEnginePlan.choose(.tinyasr, apple: [option("ru-RU")], whisperEligible: true, tiny: nil)
        XCTAssertNil(absent.primary)
        XCTAssertEqual(absent.unavailableReason, DictationEnginePlan.tinyUnavailable)
        let unsupported = DictationEnginePlan.choose(.tinyasr, apple: [option("de-DE")], whisperEligible: true, tiny: ["en", "ru", "uk"])
        XCTAssertNil(unsupported.primary)
        XCTAssertEqual(unsupported.unavailableReason, DictationEnginePlan.tinyLanguageUnavailable)
        let english = DictationEnginePlan.choose(.tinyasr, apple: [option("en-US"), option("en-GB"), option("ru-RU"), option("uk-UA")], whisperEligible: true, tiny: ["en", "ru", "uk"])
        XCTAssertEqual(english.primary, .tinyasr)
        XCTAssertNil(english.fallback)
        XCTAssertEqual(english.locales, ["en-US", "ru-RU"], "one locale per language, two at most")
        XCTAssertEqual(DictationEngineStatus.from(english, apple: [option("en-US")]), .ready)
        XCTAssertFalse(DictationEngineKind.tinyasr.isApple)
        XCTAssertTrue(DictationEngineKind.tinyasr.isLive)
        XCTAssertFalse(DictationEngineKind.whisper.isLive)
        XCTAssertTrue(DictationEngineKind.speechTranscriber.isLive)
    }

    func testManualTinyasrSkipsAnUnsupportedPreferredLocale() {
        let options = [option("de-DE"), option("ru-RU", .speechTranscriber, .needsDownload)]
        let plan = DictationEnginePlan.choose(.tinyasr, apple: options, whisperEligible: true, tiny: ["ru"])

        XCTAssertEqual(plan.primary, .tinyasr)
        XCTAssertEqual(plan.locale, "ru-RU")
        XCTAssertEqual(plan.locales, ["ru-RU"])
        XCTAssertNil(plan.fallback)
    }

    func testAFailedTinyasrPassGoesToThePlannedBackup() {
        let plan = DictationEnginePlan.choose(.automatic, apple: [option("ru-RU")], whisperEligible: true, tiny: ["ru"])
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.unavailable("down")), loudestDBFS: -20, plan: plan, retried: false), .retry(.speechTranscriber))
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.failed("busy")), loudestDBFS: -20, plan: plan, retried: true), .fail(.failed("busy")))
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .success(" привет "), loudestDBFS: -20, plan: plan, retried: false), .accept(DictationText.clean(" привет ")))
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .failure(.failed("x")), loudestDBFS: -20, plan: plan, retried: true), .fail(.failed("x")))
        let byHand = DictationEnginePlan.choose(.tinyasr, apple: [option("ru-RU")], whisperEligible: true, tiny: ["ru"])
        XCTAssertEqual(DictationFallback.decide(engine: .tinyasr, result: .failure(.failed("busy")), loudestDBFS: -20, plan: byHand, retried: false), .fail(.failed("busy")))
        let apple = DictationEnginePlan.choose(.automatic, apple: [option("en-US")], whisperEligible: true, tiny: ["ru"])
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .failure(.failed("x")), loudestDBFS: -20, plan: apple, retried: false), .retry(.whisper))
    }

    func testTheServiceBuildsWhateverLanguagesUpstreamAdds() {
        let service = HarnessPlugins.tinyasrService
        XCTAssertNil(service.range(of: "Lang::[A-Z][a-z]", options: .regularExpression))
        XCTAssertTrue(service.contains("match lang.code() {"))
        XCTAssertTrue(service.contains("_ => \"\","))
    }

    func testAFailedInstallIsWordedWithoutTheGuestMarker() {
        XCTAssertEqual(Harness.pluginInstallFailure(HarnessError.provisioning("PROVISION_FAILED tinyasr: this version didn't build")), "Install failed: this version didn't build")
        XCTAssertEqual(Harness.pluginFailureReason("PROVISION_FAILED whisper: apt packages"), "apt packages")
        XCTAssertEqual(Harness.pluginFailureReason("PROVISION_FAILED packages: the Debian packages didn't install"), "the Debian packages didn't install")
        XCTAssertEqual(Harness.pluginFailureReason("PROVISION_FAILED the disk is full: 3 MB left"), "the disk is full: 3 MB left")
        XCTAssertEqual(Harness.pluginFailureReason("PROVISION_FAILED"), "the installer stopped without saying why")
        XCTAssertFalse(Harness.pluginInstallFailure(HarnessError.provisioning("PROVISION_FAILED")).contains("PROVISION"))
        XCTAssertEqual(Harness.pluginFailureReason("the VM didn't start"), "the VM didn't start")
        XCTAssertEqual(Harness.pluginInstallFailure(HarnessError.notProvisioned), "Set up the agent's VM first, in Computer.")
    }

    func testThePluginPinsItsCommitUnlessTheLatestIsAsked() throws {
        let pinned = HarnessPlugins.tinyasr()
        XCTAssertEqual(pinned.id, HarnessPlugins.tinyasrId)
        XCTAssertTrue(HarnessPlugins.all.contains { $0.id == HarnessPlugins.tinyasrId })
        XCTAssertFalse(HarnessPlugins.defaults.contains(HarnessPlugins.tinyasrId), "it is never installed on its own")
        XCTAssertEqual(HarnessPlugins.tinyasrCommit.count, 40)
        XCTAssertTrue(pinned.installScript.contains("COMMIT=\(HarnessPlugins.tinyasrCommit)\n"))
        XCTAssertTrue(pinned.installScript.contains("PINNED=1\n"))
        XCTAssertTrue(pinned.installScript.contains("PORT=\(HarnessPlugins.tinyasrPort)\n"))
        let latest = HarnessPlugins.tinyasr(latest: true)
        XCTAssertTrue(latest.installScript.contains("COMMIT=latest\n"))
        XCTAssertTrue(latest.installScript.contains("PINNED=0\n"))
        XCTAssertFalse(latest.installScript.contains("COMMIT=\(HarnessPlugins.tinyasrCommit)\n"))
        XCTAssertEqual(latest.version, pinned.version)
        for plugin in [pinned, latest] {
            let script = HarnessPlugins.maintenanceScript(for: plugin)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-\(UUID().uuidString).sh")
            try script.write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-n", url.path]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }
}
