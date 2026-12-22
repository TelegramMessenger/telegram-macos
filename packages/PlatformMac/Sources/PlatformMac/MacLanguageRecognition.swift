import Foundation
import NaturalLanguage
import PlatformServices

final class MacLanguageRecognition: PlatformLanguageRecognition {
    private static let lock = NSLock()

    @available(macOS 10.14, *)
    private static let recognizer = NLLanguageRecognizer()

    func hypotheses(for text: String, maximum: Int) -> [String: Double] {
        guard #available(macOS 10.14, *) else { return [:] }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        Self.recognizer.processString(text)
        defer { Self.recognizer.reset() }
        var result: [String: Double] = [:]
        for (language, probability) in Self.recognizer.languageHypotheses(withMaximum: maximum) {
            result[language.rawValue] = probability
        }
        return result
    }
}
