@testable import AppWiring
import SwiftSignalKit
import TelegramCore
import XCTest

final class LanguageQuestionTests: XCTestCase {
    private func asked(_ entries: [SuggestedLocalizationEntry?], system: String = "ru", current: String = "en", languages: [String] = ["en", "ru"]) -> [String] {
        let source = ValuePipe<SuggestedLocalizationEntry?>()
        var requests: [String] = [], questions = 0
        let question = suggestedLanguage(source.signal(), system: system, current: { current }) { code in
            requests.append(code)
            return .single(LanguageSuggestion(code: code, languages: languages.map {
                LocalizationInfo(languageCode: $0, baseLanguageCode: nil, customPluralizationCode: nil, title: $0, localizedTitle: $0, isOfficial: true, totalStringCount: 1, translatedStringCount: 1, platformUrl: "")
            }, header: "", other: ""))
        }.start(next: { _ in questions += 1 })
        defer { question.dispose() }
        entries.forEach(source.putNext)
        XCTAssertLessThanOrEqual(questions, 1)
        return questions == 1 ? requests : []
    }

    private func entry(_ code: String, isSeen: Bool = false) -> SuggestedLocalizationEntry { .init(languageCode: code, isSeen: isSeen) }

    func testTheLanguageOfTheSystemIsAskedForOnce() {
        XCTAssertEqual(asked([nil]), ["ru"])
        XCTAssertEqual(asked([entry("ru")]), ["ru"])
        XCTAssertEqual(asked([nil, entry("ru"), entry("uk")]), ["ru"])
    }

    func testNothingIsAskedForALanguageThatIsKnownOrAnswered() {
        XCTAssertEqual(asked([nil, entry("en")], system: "en"), [])
        XCTAssertEqual(asked([nil, entry("ru")], current: "ru"), [])
        XCTAssertEqual(asked([entry("ru", isSeen: true)]), [])
        XCTAssertEqual(asked([entry("en")]), [])
        XCTAssertEqual(asked([entry("de")], current: "de"), [])
    }

    func testNothingIsAskedWithoutAChoice() {
        XCTAssertEqual(asked([nil], languages: ["en"]), [])
    }
}
