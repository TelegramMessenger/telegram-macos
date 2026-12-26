import XCTest
import LiveCaptionsCore
import LiveCaptionsStreams
import PlatformServices
@testable import LiveCaptions

final class LiveCaptionsCorpusTests: XCTestCase {
    private func makeClient() -> LiveCaptionsClient {
        let helper = CaptionHelper { try CaptionModels(recognizer: $0, voiceDetector: $1, threads: $2) }
        return LiveCaptionsClient(service: HeadlessIsolatedHelpers.service(.liveCaptions) { request, _ in helper.answer(request) })
    }

    func testAStreamThroughTheHelperGivesTheReferenceText() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected.json"))) as? [String: String] ?? [:]
        let client = makeClient()
        defer { client.invalidate() }
        let loaded = expectation(description: "load")
        client.load(recognizer: root.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: root.appendingPathComponent("silero_vad.onnx"), threads: 4) { result in
            XCTAssertEqual(try? result.get(), ["en", "ru", "uk"])
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 30)
        for name in ["ru-first", "uk-Lesya", "en-Daniel"] {
            let samples = littleEndianFloats(try Data(contentsOf: root.appendingPathComponent("\(name).f32")))
            let ready = expectation(description: "\(name) opens"), finished = expectation(description: name)
            var committed = "", partials = 0
            let read: ([CaptionEvent]?) -> Void = { events in
                for event in events ?? [] {
                    if case let .commit(words) = event { CaptionText.append(words, to: &committed) }
                    if case .partial = event { partials += 1 }
                }
            }
            let stream = client.openOrderedStream(languages: [String(name.prefix(2))]) { _ in ready.fulfill() }
            wait(for: [ready], timeout: 30)
            for start in stride(from: 0, to: samples.count, by: 1_600) {
                stream.decode(Array(samples[start ..< min(samples.count, start + 1_600)]), completion: read)
            }
            stream.finish {
                read($0)
                finished.fulfill()
            }
            wait(for: [finished], timeout: 30)
            XCTAssertEqual(committed, try XCTUnwrap(expected[name]), name)
            XCTAssertGreaterThan(partials, 3, name)
        }
    }
}
