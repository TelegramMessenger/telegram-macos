import Foundation
import XCTest
@testable import PlatformServices

final class PortableLanguageRecognitionTests: XCTestCase {
    private let recognition = HeadlessPlatform().languageRecognition
    private let certain = 0.9

    private func best(_ text: String) -> (language: String, value: Double)? {
        recognition.hypotheses(for: text, maximum: 1).first.map { ($0.key.rawValue, $0.value) }
    }

    private func check(_ language: String, _ text: String, line: UInt = #line) {
        let found = best(text)
        XCTAssertEqual(found?.language, language, text, line: line)
        XCTAssertGreaterThanOrEqual(found?.value ?? 0, certain, text, line: line)
    }

    func testCapitalsRepeatedLettersAndSpecialFormsDoNotMatter() {
        check("ru", "ПОЧЕМУ ТЫ НЕ ОТВЕЧАЕШЬ НА МОИ СООБЩЕНИЯ")
        check("en", "Thaaaaank youuuuuu sooooo muuuuuch")
        check("en", "Ｗｅ ｃａｎ ｍｅｅｔ ａｔ ｔｈｅ ｓｔａｔｉｏｎ ｔｏｍｏｒｒｏｗ")
        check("vi", "Hôm nay trời đẹp quá, mình đi chơi nhé".decomposedStringWithCanonicalMapping)
        check("hy", "Բարև, ինչպե՞ս ես այսօր։ Վաղը կհանդիպենք։")
        check("ja", "こんにちは、今日は元気ですか？明日会いましょう。")
        check("zh-Hans", "你好，今天过得怎么样？我们明天见。")
        check("zh-Hant", "你好，今天過得怎麼樣？我們明天見。")
        XCTAssertLessThan(probabilityOfAnotherLanguage(in: "Hello my friend example．com?Привет, как дела?", than: "en"), certain)
    }

    func testTheAnswerHoldsAtMostTheAskedNumberOfProbabilities() {
        let text = "Internet problem"
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 0), [:])
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: -1), [:])
        let all = recognition.hypotheses(for: text, maximum: 100), top = all.sorted { $0.value > $1.value }
        XCTAssertGreaterThan(all.count, 2)
        XCTAssertEqual(all[PlatformLanguage(rawValue: "nb")] ?? 0, 0.27798822749330426, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(all.values.reduce(0, +), 1.000001)
        XCTAssertTrue(all.keys.allSatisfy(recognition.languages.contains))
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 1), [top[0].key: top[0].value])
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 2), [top[0].key: top[0].value, top[1].key: top[1].value])
    }

    func testSentencesKeepEveryCharacter() {
        let expected: [[String]] = [
            ["One. ", "Two."],
            ["  Hi there! ", "How are you?  ", "Fine.\n\n", "Bye"],
            ["你好！", "今天天气很好。", "我们走吧"],
            ["यह ठीक है। ", "चलो चलें।"],
            ["آج موسم اچھا ہے۔ ", "کیا آپ آئیں گے؟ ", "ہاں"],
            ["“Really?” ", "She left (at last.) ", "Good."],
            ["First line\n", "second line\r\n", "third"],
            ["no mark at all"]
        ]
        for sentences in expected { XCTAssertEqual(recognition.sentences(in: sentences.joined()), sentences) }
        XCTAssertEqual(recognition.sentences(in: ""), [])
        XCTAssertEqual(recognition.sentences(in: " \n "), [])
    }

    private func probabilityOfAnotherLanguage(in text: String, than language: String) -> Double {
        recognition.probabilityOfAnotherLanguage(in: text) { $0.rawValue == language }
    }

    func testATextBetweenTwoCloseLanguagesIsStillForeignToOtherReaders() {
        for (language, relative, text) in [
            ("id", "ms", "Saya pergi keluar sebentar."), ("da", "nb", "Jeg kommer hjem om en time."), ("cs", "sk", "Budu doma za hodinu."), ("ru", "uk", "Мама дома, приходи.")
        ] {
            XCTAssertLessThan(best(text)?.value ?? 1, certain, text)
            XCTAssertGreaterThanOrEqual(probabilityOfAnotherLanguage(in: text, than: "en"), certain, text)
            XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: language), certain, text)
            XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: relative), certain, text)
        }
    }

    func testARecognitionWithoutItsOwnRuleTakesTheBestLanguage() {
        final class Recognition: PlatformLanguageRecognition {
            let languages = ["da", "nb"].map(PlatformLanguage.init)
            func sentences(in text: String) -> [String] { [text] }
            func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] {
                Dictionary(uniqueKeysWithValues: [("da", 0.6), ("nb", 0.4)].prefix(maximum).map { (PlatformLanguage(rawValue: $0.0), $0.1) })
            }
        }
        XCTAssertEqual(Recognition().probabilityOfAnotherLanguage(in: "Hej") { $0.rawValue == "en" }, 0.6)
        XCTAssertEqual(Recognition().probabilityOfAnotherLanguage(in: "Hej") { $0.rawValue == "da" }, 0)
    }

    func testLetterTablesAgreeWithUnicode() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../rust/language-model/tests/classification.txt").standardizedFileURL
        let rows = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline)
        var simple = "simple", lower = "lower ", previous = false
        var different: [UInt32] = []
        for value in 0 ... UInt32(0x10FFFF) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let supported = PortableLanguageRecognition.isSimple(scalar)
            if supported != previous { simple += " " + String(value, radix: 16) }
            previous = supported
            guard supported else { continue }
            let text = String(scalar)
            if text.lowercased() != text { lower += text + text.lowercased() }
            if !text.precomposedStringWithCompatibilityMapping.unicodeScalars.elementsEqual(text.unicodeScalars) { different.append(scalar.value) }
        }
        XCTAssertTrue(rows.contains(Substring(simple)))
        XCTAssertTrue(rows.contains { $0.unicodeScalars.elementsEqual(lower.unicodeScalars) })
        XCTAssertEqual(different, [])
    }
}
