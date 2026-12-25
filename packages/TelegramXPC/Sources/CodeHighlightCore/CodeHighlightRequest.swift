import Foundation
import PlatformServices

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
        let bytes = [UInt8](payload)
        guard bytes.count >= 5, bytes.count >= 5 + Int(bytes[0]) else { return nil }
        let start = 1 + Int(bytes[0])
        let count = (0 ..< 4).reduce(0) { $0 | Int(bytes[start + $1]) << ($1 * 8) }
        guard count <= CodeHighlightLimits.maximumCodeBytes, bytes.count == start + 4 + count,
              let language = String(bytes: bytes[1 ..< start], encoding: .utf8),
              let code = String(bytes: bytes[(start + 4)...], encoding: .utf8) else { return nil }
        self.init(code: code, language: language)
        guard self.language == language else { return nil }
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
        validateReply: { reply, request in CodeHighlightRequest(request).flatMap { CodeHighlightLimits.decode(reply, code: $0.code) } != nil })
}
