#if os(macOS)
import HelperBootstrap
import IsolatedXPC
#else
import IsolatedProcess
#endif
import CodeHighlightCore
import CodeHighlightTokenizerCore
import Foundation
import PlatformServices

public enum CodeHighlightService {
    static let maximumGrammarBytes = 16 * 1024 * 1024

    private static let tokenizer: CodeHighlightTokenizer? = {
        #if os(macOS)
        return Bundle.main.url(forResource: "grammars", withExtension: "dat")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap(CodeHighlightTokenizer.init)
        #else
        return loadTokenizer(from: grammarURLs())
        #endif
    }()

    public static func run() -> Never {
        #if os(macOS)
        XPCIsolatedHelper.run(.codeHighlight, prepare: {
            _ = tokenizer
            _ = Bundle.main.preferredLocalizations
            helper_bootstrap_prepare("CodeHighlightService", false)
        }, willServe: { _ = helper_bootstrap_drop() }) { request, _ in answer(request.payload, tokenizer: tokenizer) }
        #else
        ProcessIsolatedHelper.run(.codeHighlight, prepare: {
            _ = tokenizer
        }) { request, _ in answer(request.payload, tokenizer: tokenizer) }
        #endif
    }

    private static var mainBundle: Bundle? {
        #if os(Windows)
        return nil
        #else
        return .main
        #endif
    }

    static func grammarURLs(bundle: Bundle? = mainBundle, executable: URL? = executableURL(), invoked: URL? = invokedExecutableURL()) -> [URL] {
        var candidates: [URL] = []
        if let bundled = bundle?.url(forResource: "grammars", withExtension: "dat") {
            candidates.append(bundled)
        }
        #if !os(macOS)
        if let bundleSibling = bundle?.bundleURL.appendingPathComponent("grammars.dat"), !candidates.contains(bundleSibling) {
            candidates.append(bundleSibling)
        }
        #endif
        for binary in [invoked, executable].compactMap({ $0 }) {
            let sibling = binary.deletingLastPathComponent().appendingPathComponent("grammars.dat")
            if !candidates.contains(sibling) {
                candidates.append(sibling)
            }
        }
        return candidates
    }

    static func invokedExecutableURL() -> URL? {
        guard let argument = CommandLine.arguments.first, !argument.isEmpty else { return nil }
        return URL(fileURLWithPath: argument).standardizedFileURL
    }

    static func executableURL() -> URL? {
        #if os(Linux)
        return URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        #else
        return invokedExecutableURL()
        #endif
    }

    static func loadGrammarData(from url: URL, maximumBytes: Int = maximumGrammarBytes) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0,
              size <= maximumBytes,
              let data = try? Data(contentsOf: url), data.count <= maximumBytes else { return nil }
        return data
    }

    static func loadTokenizer(from candidates: [URL], maximumBytes: Int = maximumGrammarBytes) -> CodeHighlightTokenizer? {
        for url in candidates {
            if let data = loadGrammarData(from: url, maximumBytes: maximumBytes),
               let tokenizer = CodeHighlightTokenizer(grammarData: data) {
                return tokenizer
            }
        }
        return nil
    }

    static func answer(_ payload: Data, tokenizer: CodeHighlightTokenizer?) -> Result<Data, IsolatedFailureCode> {
        guard let request = CodeHighlightRequest(payload) else { return .failure(.malformedInput) }
        guard let tokenizer else { return .failure(.internalError) }
        return tokenizer.tokenize(language: request.language, code: request.code).map(Result.success) ?? .failure(.unsupportedInput)
    }
}
