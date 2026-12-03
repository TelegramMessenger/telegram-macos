import XCTest
import CodeHighlightXPC
import CodeHighlightServer

final class CodeHighlightServiceTests: XCTestCase {
    func testAnonymousXPCServiceReturnsValidatedNativeSpans() throws {
        try XCTSkipIf(CodeHighlightLimits.makeBoard() == nil, "IOSurface creation is unavailable in the execution sandbox")
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let grammar = try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
        let service = CodeHighlightService(grammarData: grammar, requiresSandbox: false)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let client = CodeHighlightClient { NSXPCConnection(listenerEndpoint: endpoint) }
        defer { listener.invalidate() }
        let done = expectation(description: "real XPC native result")
        client.highlight(code: "let value = 42", language: "swift") { spans in
            XCTAssertTrue(spans?.contains { $0.kind == .keyword } == true)
            XCTAssertTrue(spans?.contains { $0.kind == .number } == true)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        withExtendedLifetime(service) {}
    }
}
