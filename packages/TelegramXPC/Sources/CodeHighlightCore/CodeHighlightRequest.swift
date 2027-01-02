import Foundation
import PlatformServices
import TelegramRust

public struct CodeHighlightRequest: Equatable {
    public let language: String
    public let code: String

    public init?(code: String, language: String) {
        guard code.utf8.prefix(CodeHighlightLimits.maximumCodeBytes + 1).count <= CodeHighlightLimits.maximumCodeBytes,
              let language = CodeHighlightLimits.normalizedLanguage(language) else { return nil }
        self.language = language
        self.code = code
    }

    public init?(_ payload: Data) {
        guard payload.count <= CodeHighlightLimits.maximumCodeBytes + 69 else { return nil }
        let bytes = Array(payload)
        var bounds = [UInt8](repeating: 0, count: 3)
        guard telegram_code_highlight_request(0, bytes, bytes.count, &bounds, 3) == TELEGRAM_RUST_DONE else { return nil }
        language = String(decoding: bytes[Int(bounds[0]) ..< Int(bounds[1])], as: UTF8.self)
        code = String(decoding: bytes[Int(bounds[2])...], as: UTF8.self)
    }

    public var payload: Data {
        let count = code.utf8.count
        var payload = Data([UInt8(language.utf8.count)])
        payload.append(contentsOf: language.utf8)
        for shift in [0, 8, 16, 24] { payload.append(UInt8(truncatingIfNeeded: count >> shift)) }
        payload.append(contentsOf: code.utf8)
        return payload
    }
}

public extension IsolatedHelper {
    static let codeHighlight = IsolatedHelper(name: "CodeHighlightService", operations: [.codeHighlight], files: ["grammars.dat"])
}

public extension IsolatedOperationID {
    static let codeHighlight = IsolatedOperationID(rawValue: 1)
}

public extension IsolatedOperation {
    static let codeHighlight = IsolatedOperation(
        id: .codeHighlight, maximumRequestBytes: CodeHighlightLimits.maximumCodeBytes + 69, maximumReplyBytes: CodeHighlightLimits.maximumReplyBytes,
        timeLimit: CodeHighlightLimits.watchdog, validateRequest: { CodeHighlightRequest($0) != nil },
        validateReply: { reply, request in
            let bytes = Array(request)
            var bounds = [UInt8](repeating: 0, count: 3)
            return telegram_code_highlight_request(0, bytes, bytes.count, &bounds, 3) == TELEGRAM_RUST_DONE
                && CodeHighlightLimits.isValidReply(reply, code: bytes[Int(bounds[2])...])
        })
}
