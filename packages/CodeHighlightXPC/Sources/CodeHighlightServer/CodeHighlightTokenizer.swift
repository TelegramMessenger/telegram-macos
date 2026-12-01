import Foundation
import CodeHighlightNative
import CodeHighlightXPC

public final class CodeHighlightTokenizer {
    private let handle: UnsafeMutableRawPointer
    private let lock = NSLock()

    public init?(grammarData: Data) {
        guard let handle = grammarData.withUnsafeBytes({ bytes in
            CHCreate(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }) else { return nil }
        self.handle = handle
    }

    deinit { CHDestroy(handle) }

    public func tokenize(language: String, code: String) -> Data? {
        guard CodeHighlightLimits.validInput(code: code, language: language), let language = CodeHighlightLimits.normalizedLanguage(language) else { return nil }
        if code.isEmpty { return Data() }
        let bytes = Array(code.utf8)
        let capacity = min(CodeHighlightLimits.maximumSpans, max(1, bytes.count))
        var words = [UInt32](repeating: 0, count: capacity * 3)
        lock.lock()
        let count = bytes.withUnsafeBufferPointer { input in
            language.withCString { language in
                words.withUnsafeMutableBufferPointer { output in
                    CHTokenize(handle, input.baseAddress, input.count, language, output.baseAddress, capacity)
                }
            }
        }
        lock.unlock()
        guard count >= 0, count <= capacity else { return nil }
        let result = words.prefix(Int(count) * 3).map { $0.littleEndian }.withUnsafeBytes { Data($0) }
        guard CodeHighlightLimits.decode(result, code: code) != nil else { return nil }
        return result
    }
}
