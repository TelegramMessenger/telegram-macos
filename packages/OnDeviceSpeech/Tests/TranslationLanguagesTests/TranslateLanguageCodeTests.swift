import PlatformServices
import XCTest
@testable import TranslationLanguages

final class TranslateLanguageCodeTests: XCTestCase {
    func testEveryPlatformDetectsTheLanguage() {
        let text = "Сегодня очень хорошая погода, и мы идём гулять в парк."
        let previous = Platform.current
        defer { Platform.install(previous) }
        XCTAssertEqual(Translate.detectLanguage(for: text), "ru")
        Platform.install(Platform.headless())
        XCTAssertEqual(Translate.detectLanguage(for: text), "ru")
        XCTAssertNil(Translate.detectLanguage(for: "12:30"))
    }
}
