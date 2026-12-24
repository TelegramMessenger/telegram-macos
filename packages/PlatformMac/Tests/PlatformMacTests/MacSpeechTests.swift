import AVFoundation
import PlatformServices
import Speech
import XCTest
@testable import PlatformMac

final class MacSpeechTests: XCTestCase {
    func testThePlatformOffersTheSystemRecognizer() {
        XCTAssertTrue((MacPlatform() as PlatformServicing).speech is MacSpeech)
    }

    func testFilesAreTranscribedOnlyWhereTheSystemHasATranscriber() {
        guard #available(macOS 26.0, *) else {
            XCTAssertFalse(MacSpeech.shared.transcribesFiles)
            return XCTAssertNil(MacSpeech.shared.transcribe(url: URL(fileURLWithPath: "/missing.wav"), language: "en", timeout: 1))
        }
        XCTAssertEqual(MacSpeech.shared.transcribesFiles, SpeechTranscriber.isAvailable)
    }

    func testRecognitionErrorsTellSilenceAndCancellationFromFailure() {
        XCTAssertEqual([1110, 203, 216, 301, 1, 209].map(MacSpeech.end), [.silence, .stopped, .stopped, .stopped, .failed, .failed])
    }

    func testSamplesFillAMonoFloatBuffer() throws {
        let buffer = try XCTUnwrap(AVAudioFormat.mono(sampleRate: 16_000).buffer([0, 0.5, -1]))
        XCTAssertEqual(buffer.frameLength, 3)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual((0 ..< 3).compactMap { buffer.floatChannelData?[0][$0] }, [0, 0.5, -1])
    }
}
