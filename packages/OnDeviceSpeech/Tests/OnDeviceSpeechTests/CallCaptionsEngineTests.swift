import AccountTestSupport
import LiveCaptions
import PlatformServices
import SpeechRoutingCore
import XCTest
@testable import OnDeviceSpeech

@available(macOS 10.15, *)
final class CallCaptionsEngineTests: XCTestCase {
    private var directory: URL!
    private var engine: CallCaptionsRoutedEngine!
    private let lock = NSLock()
    private var shown: [[CallCaptionsState.Line]] = []
    private var failures = 0
    private var refusesStreams = false
    private var updates: [[CallCaptionsState.Line]] { lock.withLock { shown } }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("CallCaptionsEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let account = try OfflineAccount.open(at: directory.appendingPathComponent("account").path).account
        let service = HeadlessIsolatedHelpers.service(.liveCaptions(timeLimit: { _ in 5 })) { [weak self] request, _ in
            guard let operation = CaptionOperation(request.operation), let call = CaptionCall(operation, request.payload),
                  let reply = self?.answer(call.request).encode() else { return .failure(.internalError) }
            return .success(reply)
        }
        let model = directory.appendingPathComponent("model"), client = LiveCaptionsClient(service: service), loaded = expectation(description: "loaded")
        try Data([1]).write(to: model)
        client.load(recognizer: model, voiceDetector: model, threads: 1) { result in
            XCTAssertEqual(result, .success(["en"]))
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 20)
        engine = CallCaptionsRoutedEngine(store: SpeechModels(directory: directory), autoDetect: true, ownLanguage: nil, languages: CaptionLanguages(account: account, peer: nil),
                                          update: { [weak self] lines in self?.lock.withLock { self?.shown.append(lines) } },
                                          failure: { [weak self] in self?.lock.withLock { self?.failures += 1 } })
        engine.installStarting(client: client, route: SpeechRoute(key: "debug", candidates: [], languages: ["en"], variants: [:]))
    }

    override func tearDown() {
        engine.queue.sync { engine.close() }
        OfflineAccount.removeAccountDirectory(directory)
    }

    private func answer(_ request: CaptionRequest) -> CaptionReply {
        switch request {
        case .finishLoad: return .languages(["en"])
        case .open where lock.withLock({ refusesStreams }): return .refused(.streamUnavailable)
        case let .append(stream, sequence, samples):
            return .transcript(stream, sequence: sequence, events: [.commit([CaptionWord(text: "\(samples.count / 4)", start: 0, end: 1, join: false)])])
        case let .finish(stream, sequence): return .transcript(stream, sequence: sequence, events: [])
        default: return .accepted
        }
    }

    private func speak(until isDone: () -> Bool) {
        let loud = (0 ..< 960).map { Int16($0 / 24 % 2 == 0 ? 12_000 : -12_000).littleEndian }, deadline = Date().addingTimeInterval(20)
        while !isDone(), Date() < deadline {
            engine.receive(speaker: 7, sampleRate: 16_000, samples: loud.reduce(into: Data()) { data, sample in Swift.withUnsafeBytes(of: sample) { data.append(contentsOf: $0) } })
            engine.queue.sync { engine.tick() }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    func testSpeechBecomesCaptionsUntilTheCallEnds() {
        speak { updates.contains { $0.first.map { $0.text.split(separator: " ").count >= 12 } == true } }
        let lines = updates.last ?? []
        XCTAssertEqual(lines.map(\.speaker), [7])
        XCTAssertEqual(lines.first?.text.split(separator: " ").prefix(12), ["960", "960", "960", "960", "960", "960", "960", "960", "960", "960", "960", "960"])

        engine.queue.sync { engine.close() }
        let count = updates.count
        var rounds = 0
        speak { rounds += 1; return rounds > 20 }
        XCTAssertEqual(updates.count, count)
        XCTAssertEqual(failures, 0)
    }

    func testAStreamThatCannotBeOpenedEndsTheCaptionsOnce() {
        lock.withLock { refusesStreams = true }
        speak { lock.withLock { failures > 0 } }
        var rounds = 0
        speak { rounds += 1; return rounds > 20 }
        XCTAssertEqual(failures, 1)
        XCTAssertTrue(updates.isEmpty)
    }
}
