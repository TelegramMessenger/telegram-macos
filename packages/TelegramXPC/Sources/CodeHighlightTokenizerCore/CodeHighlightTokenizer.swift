import CodeHighlightCore
import Foundation

public final class CodeHighlightTokenizer {
    private static let maximumGrammarBytes = 16 * 1024 * 1024

    private var tokenizer: HighlightTokenizer
    private let lock = NSLock()

    public init?(grammarData: Data) {
        guard !grammarData.isEmpty, grammarData.count <= Self.maximumGrammarBytes else { return nil }
        let kinds = Dictionary(uniqueKeysWithValues: CodeHighlightTokenKind.allCases.map { ($0.themeKey, $0.rawValue) })
        guard let grammars = try? HighlightGrammars(Array(grammarData), kind: { kinds[$0] ?? 0 }) else { return nil }
        tokenizer = HighlightTokenizer(grammars)
    }

    public func tokenize(language: String, code: String) -> Data? {
        guard CodeHighlightLimits.validInput(code: code, language: language), let language = CodeHighlightLimits.normalizedLanguage(language) else { return nil }
        if code.isEmpty { return Data() }
        let bytes = Array(code.utf8)
        lock.lock()
        let result = try? tokenizer.tokenize(bytes, language: language)
        lock.unlock()
        guard let result, let spans = HighlightSpans(result.tokens, result.list, bytes), CodeHighlightLimits.validate(words: spans.words, count: spans.words.count / 3, code: code) else { return nil }
        var reply: [UInt8] = []
        reply.reserveCapacity(spans.words.count * 4)
        for word in spans.words {
            for shift: UInt32 in [0, 8, 16, 24] { reply.append(UInt8(truncatingIfNeeded: word >> shift)) }
        }
        return Data(reply)
    }
}
