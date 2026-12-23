import XCTest
@testable import LiveCaptions
@testable import LiveCaptionsCore

final class CaptionRecordedCorpusTests: XCTestCase {
    func testRecordedCallAudioGivesTheRecordedCaptions() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected-call.json"))) as? [String: String] ?? [:]
        XCTAssertFalse(expected.isEmpty)
        let models = try CaptionModels(recognizer: [UInt8](Data(contentsOf: root.appendingPathComponent("en-ru-uk.tzf"))), voiceDetector: [UInt8](Data(contentsOf: root.appendingPathComponent("silero_vad.onnx"))), threads: 4)
        for (key, text) in expected {
            let parts = key.split(separator: ".").map(String.init)
            let (name, suffix) = (parts[0], parts[1])
            let rate = suffix == "48k" ? 48_000 : 44_100
            let pcm = try Data(contentsOf: root.appendingPathComponent("\(name).\(suffix).s16"))
            var resampler = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let session = try XCTUnwrap(CaptionSession(models: models, languages: [String(name.prefix(2))]))
            var pending: [Float] = []
            var events: [CaptionEvent] = []
            var offset = 0
            while offset < pcm.count {
                let end = min(pcm.count, offset + rate / 100 * 2)
                pending += resampler.process(int16: pcm[offset ..< end])
                if pending.count >= 1_600 {
                    events += CaptionEvent.decodeList(session.pushRaw(try XCTUnwrap(LiveCaptionsXPCInterface.decode(LiveCaptionsXPCInterface.encode(pending)))))
                    pending.removeAll()
                }
                offset = end
            }
            events += CaptionEvent.decodeList(session.pushRaw(pending))
            events += CaptionEvent.decodeList(session.finishRaw())
            var committed = ""
            for case let .commit(words) in events {
                CaptionText.append(words, to: &committed)
            }
            XCTAssertEqual(committed, text, key)
        }
    }
}
