import Foundation
import MediaRecorder
import XCTest
@testable import ChatInputPanel

final class ChatDictationRecordingSourceTests: XCTestCase {
    private static let recording = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../MediaDecodeXPC/Tests/MediaDecodeSessionTests/media/voice.ogg").standardizedFileURL

    private func samples(at rate: Double, _ trimRange: Range<Double>?) throws -> [Float] {
        let source = ChatDictationRecordingSource(audio: .clip(try Data(contentsOf: Self.recording), trimRange: trimRange), sampleRate: rate)
        let ends = expectation(description: "the clip ends")
        var samples: [Float] = []
        source.onEnded = { ends.fulfill() }
        source.start { samples += $0 }
        wait(for: [ends], timeout: 10)
        return samples
    }

    func testAClipIsHandedOverAtTheAskedRateAndEnds() throws {
        guard RecordedOpusReader(path: Self.recording.path) != nil else { throw XCTSkip("nothing reads Opus here") }
        let whole = try samples(at: 48_000, nil), forModels = try samples(at: 16_000, nil)
        XCTAssertGreaterThan(whole.count, 24_000)
        XCTAssertEqual(forModels.count, whole.count / 3)
        XCTAssertGreaterThan(forModels.map(abs).max() ?? 0, 0.01)
        XCTAssertEqual(try samples(at: 48_000, 0.1 ..< 0.3), Array(whole[4_800 ..< 14_400]))
        XCTAssertEqual(try samples(at: 16_000, 0.1 ..< 0.3), Array(forModels[1_600 ..< 4_800]))
    }
}
