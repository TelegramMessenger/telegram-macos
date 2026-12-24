#if os(Linux)
import CodeHighlightCore
import CodeHighlightTokenizerCore
import CodeHighlightXPC
import Foundation
import IsolatedProcess
import PlatformServices
import XCTest

final class CodeHighlightProcessTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("code-highlight-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func bundledGrammarsURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat")
    }

    private func installRunner(withGrammars: Bool) throws {
        let program = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent(IsolatedHelper.codeHighlight.name)
        try FileManager.default.copyItem(at: program, to: directory.appendingPathComponent(IsolatedHelper.codeHighlight.name))
        if withGrammars {
            try FileManager.default.copyItem(at: bundledGrammarsURL(), to: directory.appendingPathComponent("grammars.dat"))
        }
    }

    private func service() -> IsolatedService {
        Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory)).isolatedService(.codeHighlight)
    }

    private func client(service: IsolatedService? = nil) -> CodeHighlightClient {
        let resolved = service ?? self.service()
        return CodeHighlightClient { resolved }
    }

    private func highlight(_ client: CodeHighlightClient, code: String, language: String, file: StaticString = #filePath, line: UInt = #line) -> [CodeHighlightSpan]? {
        let done = expectation(description: "highlight-\(language)")
        var received: [CodeHighlightSpan]?
        client.highlight(code: code, language: language) { spans in
            received = spans
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return received
    }

    func testTheProgramHighlightsCodeAndSurvivesInvalidAndUnsupportedRequests() throws {
        XCTAssertNil(highlight(client(), code: "let value = 42", language: "swift"))

        try installRunner(withGrammars: true)
        let grammars = try Data(contentsOf: bundledGrammarsURL())
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: grammars))
        let service = self.service()
        let client = self.client(service: service)

        let swiftCode = "let 🐻 = \"e\u{301} Ж\"\nlet value = 42"
        let swiftSpans = try XCTUnwrap(highlight(client, code: swiftCode, language: "swift"))
        let expectedSwift = try XCTUnwrap(tokenizer.tokenize(language: "swift", code: swiftCode).flatMap { CodeHighlightLimits.decode($0, code: swiftCode) })
        XCTAssertEqual(swiftSpans, expectedSwift)

        let pythonCode = "def answer():\n    return 42\n"
        let pythonSpans = try XCTUnwrap(highlight(client, code: pythonCode, language: "python"))
        let expectedPython = try XCTUnwrap(tokenizer.tokenize(language: "python", code: pythonCode).flatMap { CodeHighlightLimits.decode($0, code: pythonCode) })
        XCTAssertEqual(pythonSpans, expectedPython)

        let validRequest = try XCTUnwrap(CodeHighlightRequest(code: swiftCode, language: "swift"))
        XCTAssertThrowsError(try service.submitAndWait(.codeHighlight, payload: validRequest.payload.dropLast(), timeout: 10)) {
            XCTAssertEqual($0 as? IsolatedServiceError, .invalidRequest)
        }
        XCTAssertNil(highlight(client, code: "let x = 1", language: "unknownlang"))

        let reply = try service.submitAndWait(.codeHighlight, payload: validRequest.payload, timeout: 10)
        XCTAssertEqual(CodeHighlightLimits.decode(reply, code: swiftCode), expectedSwift)
    }

    func testTheProgramReturnsInternalErrorWhenGrammarsAreAbsent() throws {
        try installRunner(withGrammars: false)
        let service = self.service()
        let request = try XCTUnwrap(CodeHighlightRequest(code: "let value = 42", language: "swift"))
        XCTAssertThrowsError(try service.submitAndWait(.codeHighlight, payload: request.payload, timeout: 10)) {
            XCTAssertEqual($0 as? IsolatedServiceError, .rejected(.internalError))
        }
        XCTAssertNil(highlight(client(service: service), code: "let value = 42", language: "swift"))
    }

    func testTheProgramHandlesConcurrentClientRequestsAndCaching() throws {
        try installRunner(withGrammars: true)
        let grammars = try Data(contentsOf: bundledGrammarsURL())
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: grammars))
        let client = self.client()

        let samples: [(String, String)] = [
            ("swift", "struct Box { let count = 7 }"),
            ("python", "for i in range(3):\n    print(i)"),
            ("c", "int main(void) { return 0; }"),
            ("swift", "struct Box { let count = 7 }"),
            ("json", "{\"ok\": true, \"count\": 3}"),
        ]

        let group = DispatchGroup()
        let lock = NSLock()
        var results = Array<[CodeHighlightSpan]?>(repeating: nil, count: samples.count)

        for (index, sample) in samples.enumerated() {
            group.enter()
            client.highlight(code: sample.1, language: sample.0) { spans in
                lock.lock()
                results[index] = spans
                lock.unlock()
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 15), .success)

        for (index, sample) in samples.enumerated() {
            let expected = try XCTUnwrap(tokenizer.tokenize(language: sample.0, code: sample.1).flatMap { CodeHighlightLimits.decode($0, code: sample.1) })
            XCTAssertEqual(results[index], expected)
            XCTAssertEqual(client.cachedSpans(code: sample.1, language: sample.0), expected)
        }
    }
}
#endif
