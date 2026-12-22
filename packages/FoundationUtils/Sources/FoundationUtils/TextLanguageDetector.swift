import Foundation
import NaturalLanguage
import SwiftSignalKit

@available(macOS 10.14, *)
public enum TextLanguageDetector {
    private static let recognizer = Atomic(value: NLLanguageRecognizer())

    public static func hypotheses(for text: String, maximum: Int) -> [NLLanguage: Double] {
        recognizer.with { recognizer in
            recognizer.processString(text)
            defer { recognizer.reset() }
            return recognizer.languageHypotheses(withMaximum: maximum)
        }
    }
}
