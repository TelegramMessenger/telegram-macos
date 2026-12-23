import XCTest
@testable import PlatformMac

final class MacLanguageRecognitionTests: XCTestCase {
    private let texts = [
        "The weather is very nice today and we are going for a walk in the park.": "en",
        "Сегодня очень хорошая погода, и мы идём гулять в парк.": "ru",
        "Heute ist das Wetter sehr schön und wir gehen spazieren.": "de",
        "明日は公園へ散歩に行きましょう。": "ja"
    ]

    func testConcurrentChecksKeepTheirOwnLanguage() throws {
        guard #available(macOS 10.14, *) else { throw XCTSkip("Language detection needs macOS 10.14") }
        let recognition = MacPlatform().languageRecognition, samples = Array(texts)
        let detected = DispatchQueue(label: "detected")
        var mismatches: [String] = []
        DispatchQueue.concurrentPerform(iterations: 12) { thread in
            for round in 0 ..< 250 {
                let (text, expected) = samples[(thread + round) % samples.count]
                let language = recognition.hypotheses(for: text, maximum: 1).first?.key.rawValue
                if language != expected { detected.sync { mismatches.append("\(expected) -> \(language ?? "none")") } }
            }
        }
        XCTAssertEqual(mismatches, [])
        XCTAssertTrue(Set(texts.values).isSubset(of: recognition.languages.map(\.rawValue)))
    }

    func testSentencesKeepTheirOrder() {
        let sentences = MacPlatform().languageRecognition.sentences(in: "How are you? Сегодня хорошая погода.")
        XCTAssertEqual(sentences.map { $0.trimmingCharacters(in: .whitespaces) }, ["How are you?", "Сегодня хорошая погода."])
    }

    func testEveryPlatformSharesOneRecognizer() {
        XCTAssertTrue(MacPlatform().languageRecognition === MacPlatform().languageRecognition)
    }
}
