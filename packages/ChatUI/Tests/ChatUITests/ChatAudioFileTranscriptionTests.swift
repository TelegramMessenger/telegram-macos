import XCTest
import SwiftSignalKit; import TelegramCore
import TelegramMedia
import OpusBinding
@testable import ChatDictation
@testable import ChatInputPanel
@testable import ChatUI

final class ChatAudioFileTranscriptionTests: XCTestCase {
    private func recording(seconds: Double) throws -> Data {
        let item = TGDataItem()
        let writer = TGOggOpusWriter()
        XCTAssertTrue(writer.begin(with: item))
        var samples = [Int16](repeating: 0, count: 960)
        for _ in 0 ..< Int(seconds * 50) {
            let written = samples.withUnsafeMutableBytes { bytes in
                writer.writeFrame(bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(bytes.count))
            }
            XCTAssertTrue(written)
        }
        XCTAssertTrue(writer.writeFrame(nil, frameByteCount: 0))
        return try XCTUnwrap(item.data())
    }

    private func prepared(_ data: Data, trimRange: Range<Double>? = nil) throws -> (audio: Data, duration: Double) {
        let done = expectation(description: "prepared")
        var clip: Result<(audio: Data, duration: Double), Error>?
        let disposable = prepareAudioFileTranscription(data, trimRange: trimRange).start(next: { clip = .success(($0, $1)) }, error: { error in
            clip = .failure(error)
            done.fulfill()
        }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(clip).get()
    }

    func testPreparedClipKeepsAudioAndMeasuresDuration() throws {
        let data = try recording(seconds: 3), clip = try prepared(data)
        XCTAssertEqual(clip.audio, data)
        XCTAssertEqual(clip.duration, 3, accuracy: 0.03)
    }

    func testTrimmedClipUploadsOnlySelectedRange() throws {
        let data = try recording(seconds: 4), clip = try prepared(data, trimRange: 1 ..< 3)
        XCTAssertNotEqual(clip.audio, data)
        XCTAssertEqual(clip.duration, 2, accuracy: 0.03)
    }

    func testInvalidAndTooShortClipsFailBeforeUpload() throws {
        for data in [Data("invalid".utf8), try recording(seconds: 0.5)] {
            XCTAssertThrowsError(try prepared(data)) { XCTAssertEqual($0 as? AudioFileTranscriptionError, .invalidAudio) }
        }
    }

    func testNativeClipSourceFeedsOnlySelectedSamples() throws {
        let data = try recording(seconds: 4)
        let source = ChatDictationRecordingSource(audio: .clip(data, trimRange: 1 ..< 3), sampleRate: 48_000)
        let done = expectation(description: "native clip decoded")
        let frames = Atomic(value: 0)
        source.onEnded = { done.fulfill() }
        source.start { samples in
            _ = frames.modify { $0 + samples.count }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(frames.with { $0 }, 2 * 48000)
        source.stop()
    }

    @available(macOS 10.15, *)
    func testServerLanguageSuggestionsKeepTheirProbabilityOrder() {
        let preferences = ChatDictationEngineFactory.automaticPreferences(chatLanguage: "fr", suggestedLanguages: ["ru-RU", "en-US", "uz-UZ"])
        XCTAssertEqual(Array(preferences.prefix(3)), ["ru-RU", "en-US", "uz-UZ"])
        XCTAssertTrue(preferences.contains("fr"))
    }
}
