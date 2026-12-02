import XCTest
@testable import LiveCaptionsCore
import LiveCaptions

final class CaptionRecognizerTests: XCTestCase {
    func testEventsDecodeEveryKindAndSkipUnknownOnes() {
        let json = #"[{"type":"partial","open":[{"text":"Привет","start":0.1,"end":0.5}],"tail":[{"text":",","start":0.5,"end":0.5,"join":true}]},{"type":"commit","words":[{"text":"Hi","start":1,"end":1.2}]},{"type":"language","lang":"uk"},{"type":"eou","at":3.1,"p":0.93},{"type":"future"}]"#
        let events = CaptionEvent.decodeList(Data(json.utf8))
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events[0], .partial(open: [CaptionWord(text: "Привет", start: 0.1, end: 0.5, join: false)], tail: [CaptionWord(text: ",", start: 0.5, end: 0.5, join: true)]))
        XCTAssertEqual(events[2], .language("uk"))
        XCTAssertEqual(events[3], .endOfTurn(at: 3.1, probability: 0.93))
        if case let .partial(open, tail) = events[0] {
            XCTAssertEqual(CaptionText.join(open + tail), "Привет,")
        }
        XCTAssertEqual(CaptionEvent.decodeList(Data("[]".utf8)), [])
        XCTAssertEqual(CaptionEvent.decodeList(Data("not json".utf8)), [])
    }

    func testCorpusMatchesTheReferenceService() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let models = try CaptionModels(recognizer: Data(contentsOf: root.appendingPathComponent("en-ru-uk.tzf")), voiceDetector: Data(contentsOf: root.appendingPathComponent("silero_vad.onnx")), threads: 4)
        XCTAssertEqual(CaptionModels.libraryVersion, 3)
        XCTAssertEqual(models.languages, ["en", "ru", "uk"])
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected.json"))) as? [String: String] ?? [:]
        XCTAssertFalse(expected.isEmpty)
        for (name, text) in expected {
            let language = String(name.prefix(2))
            let samples = try Data(contentsOf: root.appendingPathComponent("\(name).f32")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let session = try XCTUnwrap(CaptionSession(models: models, languages: [language]))
            var committed = ""
            var updates = 0
            var offset = 0
            while offset < samples.count {
                let end = min(samples.count, offset + 3_200)
                for event in samples[offset ..< end].withUnsafeBufferPointer({ session.push($0) }) {
                    if case let .commit(words) = event {
                        CaptionText.append(words, to: &committed)
                    }
                    updates += 1
                }
                offset = end
            }
            for event in session.finish() {
                if case let .commit(words) = event {
                    CaptionText.append(words, to: &committed)
                }
            }
            XCTAssertEqual(committed, text, name)
            XCTAssertGreaterThan(updates, 5, name)
        }
    }

    func testTheClientKnowsTheLibraryVersion() {
        XCTAssertEqual(Int(LiveCaptionsXPCInterface.libraryVersion), CaptionModels.libraryVersion)
    }
}
