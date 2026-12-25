#if os(Windows)
import CodeHighlightCore
import CodeHighlightTokenizerCore
import CodeHighlightXPC
import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import IsolatedServiceProbes
import PlatformServices
import XCTest

final class CodeHighlightWindowsProcessTests: XCTestCase {
    private static let grammars = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        .appendingPathComponent("submodules/libprisma/libprisma/grammars.dat")
    private static let programs = Result { try IsolatedHelperFolder.make([IsolatedHelper.codeHighlight.name: IsolatedHelper.codeHighlight.name], files: [grammars]) }

    override class func tearDown() {
        if case let .success(folder) = programs { IsolatedHelperFolder.remove(folder) }
    }

    private func highlight(_ code: String, _ client: CodeHighlightClient) -> [CodeHighlightSpan]? {
        let done = expectation(description: "highlighted")
        var spans: [CodeHighlightSpan]?
        client.highlight(code: code, language: "swift") {
            spans = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return spans
    }

    func testTheProgramReadsItsGrammarsInTheSandboxAndIsStartedAgain() throws {
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: try Self.programs.get())).isolatedService(.codeHighlight)
        let client = CodeHighlightClient(cachesResults: false) { service }
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: Data(contentsOf: Self.grammars)))
        for (index, code) in ["let 🐻 = \"e\u{301} Ж\"\nlet value = 42", "func greet() -> Int { return 7 }\n", "struct A { var b = 1 }"].enumerated() {
            let expected = try XCTUnwrap(tokenizer.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
            XCTAssertFalse(expected.isEmpty)
            XCTAssertEqual(highlight(code, client), expected, code)
            XCTAssertEqual(isolated_probe_end_helper(IsolatedHelper.codeHighlight.name), 1, "\(index)")
            Thread.sleep(forTimeInterval: 0.2)
        }
    }
}
#endif
