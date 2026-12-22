import CodeHighlightCore
import CodeHighlightTokenizerCore
import XCTest
@testable import CodeHighlightServer

final class CodeHighlightServiceTests: XCTestCase {
    func testTheHelperAnswersWithTheSpansOfTheTokenizerOrAFailure() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let grammars = try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: grammars)), code = "let 🐻 = \"e\u{301} Ж\"\nlet value = 42"
        let request = try XCTUnwrap(CodeHighlightRequest(code: code, language: "swift"))
        let reply = try CodeHighlightService.answer(request.payload, tokenizer: tokenizer).get()
        XCTAssertEqual(reply, tokenizer.tokenize(language: "swift", code: code))
        XCTAssertTrue(CodeHighlightLimits.decode(reply, code: code)?.contains { $0.kind == .number } == true)
        XCTAssertEqual(CodeHighlightService.answer(request.payload.dropLast(), tokenizer: tokenizer), .failure(.malformedInput))
        XCTAssertEqual(CodeHighlightService.answer(request.payload, tokenizer: nil), .failure(.internalError))
    }
}
