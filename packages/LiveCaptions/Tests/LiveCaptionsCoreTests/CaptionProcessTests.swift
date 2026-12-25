#if os(Linux) || os(Windows)
import Foundation
import IsolatedProcess
import LiveCaptionsCore
import LiveCaptionsStreams
import PlatformServices
import XCTest
@testable import LiveCaptions

final class CaptionProcessTests: XCTestCase {
    private static let build = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-captions-" + UUID().uuidString, isDirectory: true)

    override class func setUp() {
        let files = FileManager.default
        try! files.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(Windows)
        let path = (ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? "").split(separator: ";").map { URL(fileURLWithPath: String($0)) }
        for source in [build, path.first { files.fileExists(atPath: $0.appendingPathComponent("swiftCore.dll").path) }].compactMap({ $0 }) {
            for name in try! files.contentsOfDirectory(atPath: source.path) where name.hasSuffix(".dll") {
                try! files.copyItem(at: source.appendingPathComponent(name), to: directory.appendingPathComponent(name))
            }
        }
        try! files.copyItem(at: build.appendingPathComponent(IsolatedHelper.liveCaptions.name + ".exe"), to: directory.appendingPathComponent(IsolatedHelper.liveCaptions.name + ".exe"))
        #else
        try! files.copyItem(at: build.appendingPathComponent(IsolatedHelper.liveCaptions.name), to: directory.appendingPathComponent(IsolatedHelper.liveCaptions.name))
        #endif
    }

    override class func tearDown() {
        let limit = Date(timeIntervalSinceNow: 5)
        while (try? FileManager.default.removeItem(at: directory)) == nil, Date() < limit { Thread.sleep(forTimeInterval: 0.05) }
    }

    private var client: LiveCaptionsClient!

    override func setUp() {
        client = LiveCaptionsClient(service: Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.directory)).isolatedService(.liveCaptions))
    }

    override func tearDown() { client = nil }

    private func load(_ recognizer: URL, _ voiceDetector: URL, threads: Int) -> Result<[String], LiveCaptionsClientError>? {
        var loaded: Result<[String], LiveCaptionsClientError>?
        let done = expectation(description: "load")
        client.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: threads) {
            loaded = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return loaded
    }

    func testTheProgramNamesTheReasonForEveryRefusedModel() throws {
        let model = Self.directory.appendingPathComponent("broken.tzf"), bytes = Array("TZF7".utf8) + [UInt8](repeating: 0, count: 64)
        try Data(bytes).write(to: model)
        XCTAssertThrowsError(try CaptionModels(recognizer: bytes, voiceDetector: bytes, threads: 1)) { error in
            guard case let CaptionRecognizerError.loadFailed(reason) = error else { return XCTFail("\(error)") }
            for _ in 0 ..< 2 { XCTAssertEqual(load(model, model, threads: 4), .failure(.loadFailed("the model didn't load: \(reason)"))) }
        }
    }

    private func events(_ parts: [[Float]], language: String) -> [CaptionEvent]? {
        let opened = expectation(description: "opened"), finished = expectation(description: "finished")
        opened.assertForOverFulfill = false
        var replies: [[CaptionEvent]?] = []
        let stream = client.openOrderedStream(languages: [language]) { _ in opened.fulfill() }
        guard XCTWaiter.wait(for: [opened], timeout: 60) == .completed else { return nil }
        for part in parts { stream.decode(part) { replies.append($0) } }
        stream.finish {
            replies.append($0)
            finished.fulfill()
        }
        guard XCTWaiter.wait(for: [finished], timeout: 60) == .completed, replies.allSatisfy({ $0 != nil }) else { return nil }
        return replies.flatMap { $0 ?? [] }
    }

    private func words(_ events: [CaptionEvent]) -> String {
        var text = ""
        for case let .commit(words) in events { CaptionText.append(words, to: &text) }
        return text
    }

    func testTheProgramGivesTheWordsOfTheRecognizerInThisProcess() throws {
        guard let corpus = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set") }
        let recognizer = corpus.appendingPathComponent("en-ru-uk.tzf"), voiceDetector = corpus.appendingPathComponent("silero_vad.onnx")
        let models = try CaptionModels(recognizer: [UInt8](Data(contentsOf: recognizer)), voiceDetector: [UInt8](Data(contentsOf: voiceDetector)), threads: 1)
        let languages = try XCTUnwrap(load(recognizer, voiceDetector, threads: 4)).get()
        XCTAssertEqual(languages, models.languages)
        let names = try FileManager.default.contentsOfDirectory(atPath: corpus.path).filter { $0.hasSuffix(".f32") }
        XCTAssertFalse(names.isEmpty)
        for name in names {
            let recording = littleEndianFloats(try Data(contentsOf: corpus.appendingPathComponent(name))), language = String(name.prefix(2))
            let samples = recording[...(try XCTUnwrap(recording.lastIndex { abs($0) > 0.02 }))]
            let parts = stride(from: 0, to: samples.count, by: 1_600).map { Array(samples[$0 ..< min($0 + 1_600, samples.count)]) }
            let session = try XCTUnwrap(CaptionSession(models: models, languages: [language]))
            let expected = words((parts.map(session.pushRaw) + [session.finishRaw()]).flatMap(CaptionEvent.decodeList))
            XCTAssertFalse(expected.isEmpty, name)
            XCTAssertEqual(events(parts, language: language).map(words), expected, name)
        }
    }
}
#endif
