import Foundation
import CodeHighlightCore
import CodeHighlightNative

public final class CodeHighlightTokenizer {
    private let tokenizer: UInt64
    private let lock = NSLock()

    public init?(grammarData: Data) {
        let tokenizer = CHCreate(Array(grammarData), grammarData.count)
        guard tokenizer != 0 else { return nil }
        self.tokenizer = tokenizer
    }

    deinit { CHDestroy(tokenizer) }

    public func tokenize(language: String, code: String) -> Data? {
        guard CodeHighlightLimits.validInput(code: code, language: language), let language = CodeHighlightLimits.normalizedLanguage(language) else { return nil }
        if code.isEmpty { return Data() }
        let bytes = Array(code.utf8)
        let capacity = min(CodeHighlightLimits.maximumSpans, max(1, bytes.count))
        var words = [UInt32](repeating: 0, count: capacity * 3)
        lock.lock()
        let count = CHTokenize(tokenizer, bytes, bytes.count, language, &words, capacity)
        lock.unlock()
        guard count >= 0, count <= capacity, CodeHighlightLimits.validate(words: words, count: Int(count), code: code) else { return nil }
        var encoded: [UInt8] = []
        encoded.reserveCapacity(Int(count) * 12)
        for index in 0 ..< Int(count) * 3 {
            let word = words[index]
            encoded.append(UInt8(truncatingIfNeeded: word))
            encoded.append(UInt8(truncatingIfNeeded: word >> 8))
            encoded.append(UInt8(truncatingIfNeeded: word >> 16))
            encoded.append(UInt8(truncatingIfNeeded: word >> 24))
        }
        return Data(encoded)
    }
}
