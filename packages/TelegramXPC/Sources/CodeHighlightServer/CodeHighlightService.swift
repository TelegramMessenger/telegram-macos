import CodeHighlightBootstrap
import CodeHighlightCore
import CodeHighlightTokenizerCore
import Foundation
import IsolatedXPC
import PlatformServices

public enum CodeHighlightService {
    private static let tokenizer = Bundle.main.url(forResource: "grammars", withExtension: "dat")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(CodeHighlightTokenizer.init)

    public static func run() -> Never {
        XPCIsolatedHelper.run(.codeHighlight, prepare: {
            _ = tokenizer
            _ = Bundle.main.preferredLocalizations
            code_highlight_bootstrap_prepare("CodeHighlightService")
        }, willServe: { _ = code_highlight_bootstrap_drop() }) { request, _ in answer(request.payload, tokenizer: tokenizer) }
    }

    static func answer(_ payload: Data, tokenizer: CodeHighlightTokenizer?) -> Result<Data, IsolatedFailureCode> {
        guard let request = CodeHighlightRequest(payload) else { return .failure(.malformedInput) }
        guard let tokenizer else { return .failure(.internalError) }
        return tokenizer.tokenize(language: request.language, code: request.code).map(Result.success) ?? .failure(.unsupportedInput)
    }
}
