import XCTest
@testable import PlatformServices

final class PlatformSpeechTests: XCTestCase {
    func testWithoutAProviderNothingIsRecognizedAndNoFileHasAThumbnail() {
        let platform = Platform.headless()
        var answers: [Bool] = []
        XCTAssertFalse(platform.speech.isSupported)
        XCTAssertEqual(platform.speech.supportedLocales, [])
        XCTAssertFalse(platform.speech.isAvailable(locale: "en_US", requiresOnDevice: false))
        XCTAssertFalse(platform.speech.transcribesFiles)
        XCTAssertNil(platform.speech.transcribe(url: URL(fileURLWithPath: "/tmp/file.wav"), language: "en", timeout: 1))
        platform.speech.requestAuthorization { answers.append($0) }
        platform.speech.makeRecognizer(locale: "en_US", requiresOnDevice: false, punctuates: { true }) { answers.append($0 != nil) }
        platform.workspace.thumbnail(for: URL(fileURLWithPath: "/tmp/file.txt"), size: CGSize(width: 40, height: 40), scale: 2) { answers.append($0 != nil) }
        XCTAssertEqual(answers, [false, false, false])
    }

    func testAHeadlessPlatformTakesAnotherSpeechService() {
        let speech = HeadlessSpeech()
        XCTAssertTrue(Platform.headless(speech: speech).speech === speech)
    }
}
