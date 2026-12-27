import CodeHighlightCore
import Foundation
import TelegramRust

public final class CodeHighlightTokenizer {
    private let handle: UInt64

    public init?(grammarData: Data) {
        let bytes = [UInt8](grammarData)
        guard let handle = telegram_code_highlight_open(0, bytes, bytes.count).object else { return nil }
        self.handle = handle
    }

    deinit {
        _ = loom_bridge_free(handle)
    }

    public func tokenize(language: String, code: String) -> Data? {
        guard language.utf8.prefix(65).count <= 64 else { return nil }
        var input: [UInt8] = [UInt8(language.utf8.count)]
        input.reserveCapacity(1 + language.utf8.count + code.utf8.count)
        input.append(contentsOf: language.utf8)
        input.append(contentsOf: code.utf8)
        guard let reply = telegram_code_highlight_tokenize(handle, input, input.count).bytes else { return nil }
        return Data(reply)
    }
}
