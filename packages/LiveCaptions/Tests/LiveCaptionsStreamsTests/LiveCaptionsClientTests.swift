import LiveCaptionsStreams
import PlatformServices
import XCTest
@testable import LiveCaptions

private final class EchoDecoder: CaptionStreamDecoder {
    private var count = 0

    func pushRaw(_ samples: [Float]) -> Data {
        count += 1
        return Data(#"[{"type":"commit","words":[{"text":"\#(count):\#(samples.count)","start":0,"end":1}]}]"#.utf8)
    }

    func finishRaw() -> Data { Data(#"[{"type":"commit","words":[{"text":"last","start":0,"end":1}]}]"#.utf8) }
}

private final class EchoModels: CaptionStreamModels {
    let languages = ["en", "ru"]
    func openDecoder(languages: [String]) -> CaptionStreamDecoder? { EchoDecoder() }
}

private final class Log<Value> {
    private let lock = NSLock()
    private var values: [Value] = []
    func add(_ value: Value) { lock.withLock { values.append(value) } }
    var all: [Value] { lock.withLock { values } }
}

private final class WeakModels {
    weak var models: EchoModels?
    init(_ models: EchoModels) { self.models = models }
}

final class LiveCaptionsClientTests: XCTestCase {
    private typealias Answer = HeadlessIsolatedHelpers.Answer

    private let helpers = HeadlessIsolatedHelpers()
    private let loads = Log<([UInt8], [UInt8], Int)>()
    private let models = Log<WeakModels>()
    private let lock = NSLock()
    private var helper: CaptionHelper?
    private var intercept: ((CaptionCall) -> Answer?)?
    private var directory = URL(fileURLWithPath: "")
    private var recognizer: URL { directory.appendingPathComponent("recognizer") }
    private var voiceDetector: URL { directory.appendingPathComponent("detector") }
    private lazy var service = IsolatedTransport(helper: .liveCaptions(timeLimit: { $0 == .finishLoad ? 5 : 1 }), backend: helpers)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([7, 8, 9]).write(to: recognizer)
        try Data([1, 2]).write(to: voiceDetector)
        startHelper()
        helpers.handle(IsolatedHelper.liveCaptions.name) { [weak self] request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let self, let operation = CaptionOperation(request.operation), let call = CaptionCall(operation, request.payload) else { return answer(.crash) }
                let (helper, intercept) = self.lock.withLock { (self.helper, self.intercept) }
                if let forced = intercept?(call) {
                    if case .crash = forced { self.startHelper() }
                    return answer(forced)
                }
                guard case let .success(reply)? = helper?.answer(request) else { return answer(.failure(.internalError)) }
                answer(.reply(reply))
            }
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private var launches: Int { helpers.launchCount(of: IsolatedHelper.liveCaptions.name) }

    private func startHelper() {
        let loads = self.loads, models = self.models
        let helper = CaptionHelper { recognizer, voiceDetector, threads in
            guard recognizer.first == 7 else { throw CaptionRecognizerError.loadFailed("not a model") }
            loads.add((recognizer, voiceDetector, threads))
            let loaded = EchoModels()
            models.add(WeakModels(loaded))
            return loaded
        }
        lock.withLock { self.helper = helper }
    }

    private func answerOnce(_ operation: CaptionOperation, _ answer: Answer) {
        var isSpent = false
        lock.withLock {
            intercept = { [lock] call in
                guard call.request.operation == operation else { return nil }
                return lock.withLock { () -> Answer? in
                    defer { isSpent = true }
                    return isSpent ? nil : answer
                }
            }
        }
    }

    private func load(_ client: LiveCaptionsClient) -> Result<[String], LiveCaptionsClientError>? {
        let done = expectation(description: "loaded"), results = Log<Result<[String], LiveCaptionsClientError>>()
        client.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: 3) { results.add($0); done.fulfill() }
        wait(for: [done], timeout: 20)
        return results.all.first
    }

    private func decode(_ stream: LiveCaptionsOrderedStream, _ count: Int = 1) -> [CaptionEvent]? {
        let done = expectation(description: "decoded"), results = Log<[CaptionEvent]?>()
        stream.decode([Float](repeating: 0.5, count: count)) { results.add($0); done.fulfill() }
        wait(for: [done], timeout: 20)
        return results.all.first ?? nil
    }

    private func until(_ message: String, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !condition(), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertTrue(condition(), message)
    }

    private func said(_ text: String) -> [CaptionEvent] { [.commit([CaptionWord(text: text, start: 0, end: 1, join: false)])] }

    func testAModelLargerThanAPartArrivesWhole() throws {
        let bytes = [7] + (1 ..< CaptionRequest.maximumPartBytes * 2 + 5).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }
        try Data(bytes).write(to: recognizer)
        let files = try (FileHandle(forReadingFrom: recognizer), FileHandle(forReadingFrom: voiceDetector))
        let clients = (0 ..< 3).map { _ in LiveCaptionsClient(service: service) }
        let done = expectation(description: "loaded")
        done.expectedFulfillmentCount = clients.count
        for client in clients {
            client.load(recognizer: files.0, voiceDetector: files.1, threads: 99) { result in
                XCTAssertEqual(result, .success(["en", "ru"]))
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 60)
        XCTAssertEqual(loads.all.count, 3)
        for load in loads.all {
            XCTAssertTrue(load.0 == bytes)
            XCTAssertEqual(load.1, [1, 2])
            XCTAssertEqual(load.2, 8)
        }
        XCTAssertEqual(clients.map(\.availableLanguages), Array(repeating: ["en", "ru"], count: 3))
        XCTAssertEqual(launches, 1)
    }

    func testAModelThatCannotLoadGivesItsReason() throws {
        let client = LiveCaptionsClient(service: service)
        try Data([1]).write(to: recognizer)
        XCTAssertEqual(load(client), .failure(.loadFailed("the model didn't load: not a model")))
        try Data().write(to: recognizer)
        XCTAssertEqual(load(client), .failure(.loadFailed("the model file can't be read")))
        try FileManager.default.removeItem(at: recognizer)
        XCTAssertEqual(load(client), .failure(.loadFailed("the model file can't be opened")))
        XCTAssertEqual(load(LiveCaptionsClient(service: Platform.headless().isolatedService(.liveCaptions))), .failure(.loadFailed("the model file can't be opened")))
        try Data([7]).write(to: recognizer)
        XCTAssertEqual(load(LiveCaptionsClient(service: Platform.headless().isolatedService(.liveCaptions))), .failure(.serviceMissing))
        XCTAssertNil(LiveCaptionsClient.embedded())
        XCTAssertEqual(load(client), .success(["en", "ru"]))
    }

    func testOnlyRegularFilesAreSent() throws {
        let pipe = Pipe(), file = try FileHandle(forReadingFrom: recognizer)
        pipe.fileHandleForWriting.write(Data([1, 2, 3]))
        let client = LiveCaptionsClient(service: service)
        for wrong in [pipe.fileHandleForReading, FileHandle.nullDevice] {
            let done = expectation(description: "refused")
            client.load(recognizer: wrong, voiceDetector: file, threads: 1) { result in
                XCTAssertEqual(result, .failure(.loadFailed("the model file can't be read")))
                done.fulfill()
            }
            wait(for: [done], timeout: 20)
        }
        XCTAssertEqual(launches, 0)
    }

    func testTheLastCaptionsArriveInOrderAfterClosing() {
        let client = LiveCaptionsClient(service: service)
        XCTAssertEqual(load(client), .success(["en", "ru"]))
        for _ in 0 ..< 20 {
            let finished = expectation(description: "last captions"), received = Log<[CaptionEvent]>(), last = said("last")
            let stream = client.openStream(languages: ["en"]) { events in
                received.add(events)
                if events == last { finished.fulfill() }
            }
            stream.append([0.5])
            stream.append([Float](repeating: 0, count: LiveCaptionsXPCInterface.maximumAppendSamples + 1))
            stream.close()
            stream.append([0.5])
            wait(for: [finished], timeout: 20)
            XCTAssertEqual(received.all, [said("1:1"), said("2:16000"), said("3:1"), last])
        }
    }

    func testWaitingAudioIsBounded() {
        let client = LiveCaptionsClient(service: service), received = Log<[CaptionEvent]>()
        lock.withLock { intercept = { call in if call.request.operation == .finishLoad { Thread.sleep(forTimeInterval: 0.3) }; return nil } }
        let loaded = expectation(description: "loaded")
        client.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: 1) { _ in loaded.fulfill() }
        let stream = client.openStream(languages: ["en"]) { received.add($0) }
        for size in 1 ... 70 { stream.append([Float](repeating: 0, count: 16_000 - size)) }
        wait(for: [loaded], timeout: 20)
        until("the waiting audio is decoded") { received.all.last == said("62:15930") }
        XCTAssertEqual(received.all.first, said("1:15991"))
        withExtendedLifetime(stream) {}
    }

    func testACrashSuspendsReloadsAndReconnects() {
        let client = LiveCaptionsClient(service: service), states = Log<LiveCaptionsOrderedState>(), live = Log<[CaptionEvent]>()
        XCTAssertEqual(load(client), .success(["en", "ru"]))
        let ordered = client.openOrderedStream(languages: ["en"]) { states.add($0) }
        let stream = client.openStream(languages: ["ru"]) { live.add($0) }
        until("ready") { states.all == [.ready] }
        XCTAssertEqual(decode(ordered), said("1:1"))
        stream.append([0])
        until("live") { live.all == [said("1:1")] }
        answerOnce(.append, .crash)
        XCTAssertNil(decode(ordered))
        until("reconnected") { states.all == [.ready, .suspended, .reconnected] }
        XCTAssertEqual(launches, 2)
        XCTAssertEqual(loads.all.count, 2)
        XCTAssertEqual(decode(ordered, 2), said("1:2"))
        stream.append([0, 0, 0])
        until("live again") { live.all == [said("1:1"), said("1:3")] }
        let finished = expectation(description: "finished")
        ordered.finish { XCTAssertEqual($0, self.said("last")); finished.fulfill() }
        wait(for: [finished], timeout: 20)
        XCTAssertNil(decode(ordered))
    }

    func testASecondCrashWhileReloadingStops() {
        let client = LiveCaptionsClient(service: service), states = Log<LiveCaptionsOrderedState>()
        XCTAssertEqual(load(client), .success(["en", "ru"]))
        let ordered = client.openOrderedStream(languages: ["en"]) { states.add($0) }
        until("ready") { states.all == [.ready] }
        lock.withLock { intercept = { [.append, .finishLoad].contains($0.request.operation) ? .crash : nil } }
        XCTAssertNil(decode(ordered))
        until("failed") { states.all == [.ready, .suspended, .failed] }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(launches, 2)
        XCTAssertEqual(states.all, [.ready, .suspended, .failed])
        XCTAssertEqual(client.availableLanguages, [])
        lock.withLock { intercept = nil }
        XCTAssertEqual(load(client), .success(["en", "ru"]))
    }

    func testHostileRepliesNeverReachTheCaptions() throws {
        let other = CaptionReply.transcript(1, sequence: 9, events: said("forged")).encode()
        let hostile: [Answer] = [.unchecked(Data()), .unchecked(Data([1, 0, 0, 0, 0])), .unchecked(Data([2] + [UInt8](repeating: 255, count: 40))),
                                 .unchecked(try XCTUnwrap(other)), .unchecked(Data(count: CaptionOperation.append.maximumReplyBytes + 1)), .bytes(Data([0]))]
        for (index, answer) in hostile.enumerated() {
            let client = LiveCaptionsClient(service: service), states = Log<LiveCaptionsOrderedState>()
            XCTAssertEqual(load(client), .success(["en", "ru"]))
            let ordered = client.openOrderedStream(languages: ["en"]) { states.add($0) }
            until("ready") { states.all == [.ready] }
            answerOnce(.append, answer)
            let done = expectation(description: "decoded \(index)")
            ordered.decode([0.5]) { XCTAssertNil($0, "\(index)"); done.fulfill() }
            if case .bytes = answer { wait(for: [done], timeout: 20); continue }
            wait(for: [done], timeout: 20)
            until("reconnected \(index)") { states.all == [.ready, .suspended, .reconnected] }
            XCTAssertEqual(decode(ordered), said("1:1"))
            client.invalidate()
        }
    }

    func testAForgedLanguageListIsNotAModel() {
        let client = LiveCaptionsClient(service: service)
        answerOnce(.finishLoad, .unchecked(Data([1, 0, 0, 0, 1, 0, 0, 0, 0])))
        XCTAssertEqual(load(client), .failure(.loadFailed("the service connection was lost: invalidReply")))
        XCTAssertEqual(load(client), .success(["en", "ru"]))
    }

    func testClientsShareAHelperAndReleaseOnlyTheirModel() {
        let first = LiveCaptionsClient(service: service), second = LiveCaptionsClient(service: service), states = Log<LiveCaptionsOrderedState>()
        XCTAssertEqual(load(first), .success(["en", "ru"]))
        XCTAssertEqual(load(second), .success(["en", "ru"]))
        let ordered = second.openOrderedStream(languages: ["en"]) { states.add($0) }
        until("ready") { states.all == [.ready] }
        first.invalidate()
        until("the first model is freed") { models.all[0].models == nil }
        XCTAssertNotNil(models.all[1].models)
        XCTAssertEqual(decode(ordered), said("1:1"))
        XCTAssertEqual(load(second), .success(["en", "ru"]))
        until("the replaced model is freed") { models.all[1].models == nil }
        until("reconnected") { states.all == [.ready, .suspended, .reconnected] }
        XCTAssertEqual(decode(ordered), said("1:1"))
        XCTAssertEqual(launches, 1)
    }

    func testAnAbandonedLoadIsReleasedToo() {
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        lock.withLock {
            intercept = { call in
                guard call.request.operation == .finishLoad else { return nil }
                entered.signal()
                resume.wait()
                return nil
            }
        }
        var client: LiveCaptionsClient? = LiveCaptionsClient(service: service)
        let done = expectation(description: "loaded"), results = Log<Result<[String], LiveCaptionsClientError>>()
        client?.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: 1) { results.add($0); done.fulfill() }
        entered.wait()
        client?.invalidate()
        client = nil
        resume.signal()
        wait(for: [done], timeout: 20)
        XCTAssertEqual(results.all, [.failure(.loadFailed("the client is gone"))])
        until("the model is freed") { models.all.count == 1 && models.all[0].models == nil }
    }

    func testAStreamThatNeverOpensFails() {
        let client = LiveCaptionsClient(service: service, orderedOpenTimeout: 0.2), states = Log<LiveCaptionsOrderedState>()
        XCTAssertEqual(load(client), .success(["en", "ru"]))
        lock.withLock { intercept = { call in if call.request.operation == .open { Thread.sleep(forTimeInterval: 0.5) }; return nil } }
        let slow = client.openOrderedStream(languages: ["en"]) { states.add($0) }
        until("failed") { states.all == [.failed] }
        XCTAssertNil(decode(slow))
        lock.withLock { intercept = nil }
        let unknown = client.openOrderedStream(languages: ["xx"]) { states.add($0) }
        until("unknown language") { states.all == [.failed, .failed] }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(states.all, [.failed, .failed])
        let streams = (0 ..< LiveCaptionsXPCInterface.maximumStreams).map { _ in client.openOrderedStream(languages: ["en"]) { states.add($0) } }
        until("every slot is free again") { states.all.count == 2 + streams.count }
        XCTAssertEqual(states.all.suffix(streams.count), Array(repeating: .ready, count: streams.count)[...])
        withExtendedLifetime((unknown, slow)) {}
    }

    func testAnUnknownSessionAndTooManyAreRefused() {
        let helper = CaptionHelper { _, _, _ in EchoModels() }
        let service = HeadlessIsolatedHelpers.service(.liveCaptions) { request, _ in helper.answer(request) }
        func ask(_ session: UInt64, _ request: CaptionRequest) -> CaptionReply? {
            let call = CaptionCall(session: session, request: request)
            return (try? service.submitAndWait(request.operation.id, payload: call.encode() ?? Data(), timeout: 10)).flatMap { CaptionReply($0, answering: request) }
        }
        let begin = CaptionRequest.beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 1)
        XCTAssertEqual(ask(1, .open(1, languages: "en")), .refused(.modelMissing))
        XCTAssertEqual(ask(1, .release), .accepted)
        for session in 1 ... UInt64(CaptionHelper.maximumSessions) { XCTAssertEqual(ask(session, begin), .accepted) }
        XCTAssertEqual(ask(99, begin), .refused(.busy))
        XCTAssertEqual(ask(3, .release), .accepted)
        XCTAssertEqual(ask(99, begin), .accepted)
        XCTAssertEqual(ask(3, .finishLoad), .refused(.modelMissing))
        XCTAssertNil(ask(0, .release))
        XCTAssertNil(ask(1, .close(-1)))
    }

    func testHelperExecutableDetectionChecksRegularExecutableFile() throws {
        let folder = directory.appendingPathComponent("helper-check", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertFalse(LiveCaptionsClient.hasHelperExecutable(in: folder))

        let target = folder.appendingPathComponent(LiveCaptionsClient.helperExecutableName)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        XCTAssertFalse(LiveCaptionsClient.hasHelperExecutable(in: folder))
        try FileManager.default.removeItem(at: target)

        try Data("helper".utf8).write(to: target)
        #if os(Windows)
        XCTAssertFalse(LiveCaptionsClient.hasHelperExecutable(in: folder))
        try FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: target)
        XCTAssertTrue(LiveCaptionsClient.hasHelperExecutable(in: folder))
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        XCTAssertFalse(LiveCaptionsClient.hasHelperExecutable(in: folder))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        XCTAssertTrue(LiveCaptionsClient.hasHelperExecutable(in: folder))
        #endif

        let linkFolder = directory.appendingPathComponent("helper-symlink", isDirectory: true)
        try FileManager.default.createDirectory(at: linkFolder, withIntermediateDirectories: true)
        let linkTarget = linkFolder.appendingPathComponent(LiveCaptionsClient.helperExecutableName)
        if (try? FileManager.default.createSymbolicLink(at: linkTarget, withDestinationURL: target)) != nil {
            XCTAssertFalse(LiveCaptionsClient.hasHelperExecutable(in: linkFolder))
        }
    }
}
