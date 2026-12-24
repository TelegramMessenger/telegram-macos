import CodeHighlightCore
import CodeHighlightTokenizerCore
import CodeHighlightXPC
import Foundation
import PlatformServices
import XCTest
@testable import CodeHighlightServer

final class CodeHighlightServiceTests: XCTestCase {
    private func bundledGrammarsURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat")
    }

    func testTheHelperAnswersWithTheSpansOfTheTokenizerOrAFailure() throws {
        let grammars = try Data(contentsOf: bundledGrammarsURL())
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: grammars)), code = "let 🐻 = \"e\u{301} Ж\"\nlet value = 42"
        let request = try XCTUnwrap(CodeHighlightRequest(code: code, language: "swift"))
        let reply = try CodeHighlightService.answer(request.payload, tokenizer: tokenizer).get()
        XCTAssertEqual(reply, tokenizer.tokenize(language: "swift", code: code))
        XCTAssertTrue(CodeHighlightLimits.decode(reply, code: code)?.contains { $0.kind == .number } == true)
        XCTAssertEqual(CodeHighlightService.answer(request.payload.dropLast(), tokenizer: tokenizer), .failure(.malformedInput))
        XCTAssertEqual(CodeHighlightService.answer(request.payload, tokenizer: nil), .failure(.internalError))
    }

    func testHelperLoadsGrammarsBesideExecutableAndRejectsInvalidFiles() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ch-grammars-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let executable = scratch.appendingPathComponent("CodeHighlightService")
        let sibling = scratch.appendingPathComponent("grammars.dat")
        let invokedDir = scratch.appendingPathComponent("invoked", isDirectory: true)
        let invokedExecutable = invokedDir.appendingPathComponent("CodeHighlightService")
        let invokedSibling = invokedDir.appendingPathComponent("grammars.dat")
        let candidates = CodeHighlightService.grammarURLs(executable: executable, invoked: invokedExecutable)
        XCTAssertTrue(candidates.contains(invokedSibling))
        XCTAssertTrue(candidates.contains(sibling))
        if let invokedIndex = candidates.firstIndex(of: invokedSibling), let resolvedIndex = candidates.firstIndex(of: sibling) {
            XCTAssertLessThan(invokedIndex, resolvedIndex)
        }
        XCTAssertNil(CodeHighlightService.loadGrammarData(from: sibling))

        let empty = scratch.appendingPathComponent("empty.dat")
        try Data().write(to: empty)
        XCTAssertNil(CodeHighlightService.loadGrammarData(from: empty))
        XCTAssertNil(CodeHighlightService.loadGrammarData(from: scratch))

        let bundled = try Data(contentsOf: bundledGrammarsURL())
        try bundled.write(to: sibling)
        XCTAssertNil(CodeHighlightService.loadGrammarData(from: sibling, maximumBytes: 64))
        XCTAssertEqual(CodeHighlightService.loadGrammarData(from: sibling), bundled)

        let tokenizer = try XCTUnwrap(CodeHighlightService.loadTokenizer(from: [empty, sibling]))
        let request = try XCTUnwrap(CodeHighlightRequest(code: "let answer = 42", language: "swift"))
        let reply = try CodeHighlightService.answer(request.payload, tokenizer: tokenizer).get()
        XCTAssertTrue(CodeHighlightLimits.decode(reply, code: request.code)?.contains { $0.kind == .number } == true)
    }

    func testClientRoundTripsThroughCodeHighlightServiceAnswer() throws {
        let grammars = try Data(contentsOf: bundledGrammarsURL())
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: grammars))
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(IsolatedHelper.codeHighlight.name) { request, reply in
            switch CodeHighlightService.answer(request.payload, tokenizer: tokenizer) {
            case let .success(data):
                reply(.reply(data))
            case let .failure(code):
                reply(.failure(code))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.codeHighlight)
        let client = CodeHighlightClient(cachesResults: false) { service }
        let code = "func greet() -> Int { return 7 }\n"
        let done = expectation(description: "round-trip")
        client.highlight(code: code, language: "swift") { spans in
            XCTAssertNotNil(spans)
            XCTAssertTrue(spans?.contains { $0.kind == .keyword } == true)
            XCTAssertTrue(spans?.contains { $0.kind == .number } == true)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
