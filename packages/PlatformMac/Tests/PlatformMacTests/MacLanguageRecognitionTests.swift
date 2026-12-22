@testable import PlatformMac
import XCTest

final class MacLanguageRecognitionTests: XCTestCase {
    func testHypothesesNameTheLanguageOfEachTextOnItsOwn() throws {
        guard #available(macOS 10.14, *) else { throw XCTSkip("Language recognition needs macOS 10.14") }
        let recognition = MacPlatform.makePlatformServices().languageRecognition
        for (text, code) in [("The weather is lovely today and we are going to the park.", "en"),
                             ("Сегодня хорошая погода, и мы идём гулять в парк.", "ru"),
                             ("Das Wetter ist heute schön und wir gehen in den Park.", "de")] {
            let hypotheses = recognition.hypotheses(for: text, maximum: 4)
            XCTAssertLessThanOrEqual(hypotheses.count, 4)
            XCTAssertEqual(hypotheses.max { $0.value < $1.value }?.key, code)
        }
    }
}
